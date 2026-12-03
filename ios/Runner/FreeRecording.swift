import CoreLocation
import Flutter
import Foundation

/// A manually started Core Location session. The native side persists fixes so Flutter
/// navigation and screen locking don't own the lifetime of the recording.
final class FreeRecording: NSObject, CLLocationManagerDelegate {
  private struct Fix: Codable {
    let lat: Double
    let lon: Double
    let elevation: Double?
    let time: Date
  }

  private let locations = CLLocationManager()
  private let channel: FlutterMethodChannel
  private let files = FileManager.default
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()
  private var pendingStart: FlutterResult?
  private var started: Date?
  private var currentFile: URL?
  private var lastTime: Date?
  private var count = 0

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app.aret/free_recording", binaryMessenger: messenger)
    super.init()
    locations.delegate = self
    locations.activityType = .fitness
    locations.desiredAccuracy = kCLLocationAccuracyBest
    locations.distanceFilter = 5
    locations.pausesLocationUpdatesAutomatically = false
    locations.showsBackgroundLocationIndicator = true
    channel.setMethodCallHandler { [weak self] call, reply in
      guard let self else {
        reply(FlutterError(code: "unavailable", message: nil, details: nil))
        return
      }
      switch call.method {
      case "status":
        reply(self.status)
      case "start":
        self.requestStart(reply)
      case "stop":
        let points = self.count
        self.stop()
        reply(points)
      case "list":
        self.read(reply) { try self.list() }
      case "gpx":
        self.read(reply) { try self.gpx(id: call.arguments as? String) }
      case "delete":
        self.read(reply) {
          try self.files.removeItem(at: self.savedFile(id: call.arguments as? String))
          return NSNull()
        }
      default:
        reply(FlutterMethodNotImplemented)
      }
    }
  }

  private var status: [String: Any] { ["recording": started != nil, "points": count] }

  private func fail(_ result: FlutterResult, _ code: String) {
    result(FlutterError(code: code, message: nil, details: nil))
  }

  private func directory() throws -> URL {
    let base = try files.url(
      for: .applicationSupportDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true
    )
    var dir = base.appendingPathComponent("private-recordings", isDirectory: true)
    try files.createDirectory(at: dir, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try dir.setResourceValues(values)
    return dir
  }

  private func requestStart(_ reply: @escaping FlutterResult) {
    guard started == nil, pendingStart == nil else {
      fail(reply, "busy")
      return
    }
    switch locations.authorizationStatus {
    case .notDetermined:
      pendingStart = reply
      locations.requestWhenInUseAuthorization()
    case .authorizedAlways, .authorizedWhenInUse:
      begin(reply)
    default:
      fail(reply, "permission")
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    switch manager.authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse:
      if let reply = pendingStart {
        pendingStart = nil
        begin(reply)
      }
    case .notDetermined:
      break
    default:
      if let reply = pendingStart {
        pendingStart = nil
        fail(reply, "permission")
      }
      if started != nil { stop(error: "permission") }
    }
  }

  private func begin(_ reply: FlutterResult) {
    guard locations.accuracyAuthorization == .fullAccuracy else {
      fail(reply, "accuracy")
      return
    }
    do {
      let file = try directory().appendingPathComponent(UUID().uuidString + ".jsonl")
      // Excluded from backup; this class still allows appending once the phone locks.
      try Data().write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      currentFile = file
      started = Date()
      lastTime = nil
      count = 0
      locations.allowsBackgroundLocationUpdates = true
      locations.startUpdatingLocation()
      reply(status)
    } catch {
      fail(reply, "storage")
    }
  }

  private func stop(error: String? = nil) {
    locations.stopUpdatingLocation()
    locations.allowsBackgroundLocationUpdates = false
    if error == nil, count == 0, let file = currentFile { try? files.removeItem(at: file) }
    started = nil
    currentFile = nil
    var update = status
    if let error { update["error"] = error }
    channel.invokeMethod("changed", arguments: update)
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations fixes: [CLLocation]) {
    guard let file = currentFile, let started else { return }
    // Ignore cached fixes from before Start, invalid locations and duplicates. Don't
    // invent zero elevation when the receiver has no valid vertical measurement.
    let samples = fixes.sorted { $0.timestamp < $1.timestamp }
    var batch = Data()
    var nextTime = lastTime
    var added = 0
    do {
      for location in samples {
        guard location.timestamp >= started,
              nextTime.map({ location.timestamp > $0 }) ?? true,
              location.horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(location.coordinate) else { continue }
        let altitude = location.verticalAccuracy >= 0 && location.altitude.isFinite
          ? location.altitude : nil
        let fix = Fix(
          lat: location.coordinate.latitude, lon: location.coordinate.longitude,
          elevation: altitude, time: location.timestamp
        )
        batch.append(try encoder.encode(fix))
        batch.append(0x0A)
        nextTime = location.timestamp
        added += 1
      }
      guard added > 0 else { return }
      let handle = try FileHandle(forWritingTo: file)
      defer { try? handle.close() }
      try handle.seekToEnd()
      try handle.write(contentsOf: batch)
      try handle.synchronize()
      lastTime = nextTime
      count += added
      channel.invokeMethod("changed", arguments: status)
    } catch {
      stop(error: "storage")
    }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    // No fix yet is often temporary. Revoked permission is terminal.
    guard started != nil, (error as? CLError)?.code == .denied else { return }
    stop(error: "permission")
  }

  private func read(_ result: FlutterResult, _ action: () throws -> Any) {
    do { result(try action()) } catch { fail(result, "storage") }
  }

  private func fixes(in file: URL) throws -> [Fix] {
    // Independent lines preserve earlier fixes if the app stops during a write.
    try Data(contentsOf: file).split(separator: 0x0A)
      .compactMap { try? decoder.decode(Fix.self, from: Data($0)) }
  }

  private func list() throws -> [[String: Any]] {
    let urls = try files.contentsOfDirectory(at: directory(), includingPropertiesForKeys: nil)
    var rows: [[String: Any]] = []
    for file in urls where file.pathExtension == "jsonl" && file != currentFile {
      let points = try fixes(in: file)
      guard let first = points.first, let last = points.last else { continue }
      rows.append([
        "id": file.deletingPathExtension().lastPathComponent,
        "started": first.time.timeIntervalSince1970,
        "seconds": last.time.timeIntervalSince(first.time),
        "points": points.count,
      ])
    }
    return rows.sorted { ($0["started"] as? Double ?? 0) > ($1["started"] as? Double ?? 0) }
  }

  private func savedFile(id: String?) throws -> URL {
    guard let id, let uuid = UUID(uuidString: id) else { throw CocoaError(.fileReadInvalidFileName) }
    let file = try directory().appendingPathComponent(uuid.uuidString + ".jsonl")
    guard file != currentFile else { throw CocoaError(.fileReadNoPermission) }
    return file
  }

  private func gpx(id: String?) throws -> FlutterStandardTypedData {
    let file = try savedFile(id: id)
    let dateFormat = ISO8601DateFormatter()
    dateFormat.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    var gpx = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
    gpx += "<gpx version=\"1.1\" creator=\"ARET\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><trkseg>\n"
    let posix = Locale(identifier: "en_US_POSIX")
    for fix in try fixes(in: file) {
      // GPX latitude, longitude and elevation are decimals, not scientific notation.
      let lat = String(format: "%.8f", locale: posix, fix.lat)
      let lon = String(format: "%.8f", locale: posix, fix.lon)
      gpx += "<trkpt lat=\"\(lat)\" lon=\"\(lon)\">"
      if let elevation = fix.elevation {
        let metres = String(format: "%.2f", locale: posix, elevation)
        gpx += "<ele>\(metres)</ele>"
      }
      gpx += "<time>\(dateFormat.string(from: fix.time))</time></trkpt>\n"
    }
    gpx += "</trkseg></trk></gpx>"
    return FlutterStandardTypedData(bytes: Data(gpx.utf8))
  }
}
