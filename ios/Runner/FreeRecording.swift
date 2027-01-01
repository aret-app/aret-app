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
    /// Metres per second; absent when Core Location has no valid speed (and in older files).
    let speed: Double?
    let time: Date
  }

  /// The route a recording follows, kept beside its fixes in `<id>.json`.
  private struct Meta: Codable {
    struct Route: Codable {
      let kind: String
      let ref: String
    }

    let route: Route?
    var title: String?
    /// `[lon, lat]` where the hike ends; for a loop or an out-and-back, its start.
    let end: [Double]?
    let loop: Bool
    var completed: Bool
    // Absent on legacy hikes, which retain their existing consent policy.
    var localOnly: Bool?
    let created: Date
  }

  /// A fix is saved once the hiker has moved this far from the last one: standing still records
  /// nothing, which is how breaks show (`breaks.dart`).
  private static let stepM: CLLocationDistance = 5

  private let locations = CLLocationManager()
  private let channel: FlutterMethodChannel
  private let files = FileManager.default
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()
  private var pendingStart: FlutterResult?
  private var pendingArgs: [String: Any] = [:]
  private var started: Date?
  private var currentFile: URL?
  private var currentMeta: Meta?
  private var lastTime: Date?
  /// The last fix saved since Start; nil until the first, so the first fresh fix is always saved.
  private var lastSaved: CLLocation?
  private var count = 0

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app.aret/free_recording", binaryMessenger: messenger)
    super.init()
    locations.delegate = self
    locations.activityType = .fitness
    locations.desiredAccuracy = kCLLocationAccuracyBest
    // No distanceFilter: iOS measures it from the last fix it delivered, even across stop and
    // start, and the cached fix it replays on start is older than Start, so it is dropped. Starting
    // again within 5 m of where the last recording stopped then got no fix at all. The 5 m step is
    // applied in didUpdateLocations, from the last fix saved since Start.
    locations.pausesLocationUpdatesAutomatically = false
    locations.showsBackgroundLocationIndicator = true
    channel.setMethodCallHandler { [weak self] call, reply in
      guard let self else {
        reply(FlutterError(code: "unavailable", message: nil, details: nil))
        return
      }
      switch call.method {
      case "locationAccess":
        // Inspect only. requestStart owns the permission prompt.
        switch self.locations.authorizationStatus {
        case .notDetermined: reply("pending")
        case .authorizedAlways, .authorizedWhenInUse:
          reply(self.locations.accuracyAuthorization == .fullAccuracy ? "allowed" : "accuracy")
        default: reply("permission")
        }
      case "status":
        reply(self.status)
      case "start":
        self.requestStart(call.arguments as? [String: Any] ?? [:], reply)
      case "stop":
        let points = self.count
        let completed = (call.arguments as? [String: Any])?["completed"] as? Bool ?? false
        // Commit the completion flag before ending capture. Keep recording on a write failure.
        if completed && points > 0 {
          guard let file = self.currentFile, var meta = self.currentMeta else {
            self.fail(reply, "storage")
            return
          }
          meta.completed = true
          do { try self.writeMeta(meta, for: file) } catch {
            self.fail(reply, "storage")
            return
          }
        }
        self.stop()
        reply(points)
      case "list":
        self.read(reply) { try self.list() }
      case "points":
        let args = call.arguments as? [String: Any]
        self.read(reply) {
          try self.points(id: args?["id"] as? String, from: args?["from"] as? Int ?? 0)
        }
      case "gpx":
        self.read(reply) { try self.gpx(id: call.arguments as? String) }
      case "rename":
        let args = call.arguments as? [String: Any]
        self.read(reply) {
          try self.rename(id: args?["id"] as? String, title: args?["title"] as? String)
          return NSNull()
        }
      case "finishPaused":
        // Pause already flushed this file. Complete it without restarting location capture.
        let args = call.arguments as? [String: Any]
        self.read(reply) {
          let file = try self.savedFile(id: args?["id"] as? String)
          var meta = try self.readMeta(file)
          guard !meta.completed, let title = args?["title"] as? String else {
            throw CocoaError(.fileWriteUnknown)
          }
          meta.title = title
          meta.completed = true
          try self.writeMeta(meta, for: file)
          return NSNull()
        }
      case "delete":
        self.read(reply) {
          let file = try self.savedFile(id: call.arguments as? String)
          try self.files.removeItem(at: file)
          try? self.files.removeItem(at: self.metaFile(file))
          return NSNull()
        }
      default:
        reply(FlutterMethodNotImplemented)
      }
    }
  }

  private var status: [String: Any] {
    var status: [String: Any] = ["recording": started != nil, "points": count]
    if started != nil, let file = currentFile {
      status["id"] = file.deletingPathExtension().lastPathComponent
      if let meta = currentMeta {
        if let route = meta.route { status["route"] = ["kind": route.kind, "ref": route.ref] }
        if let title = meta.title { status["title"] = title }
        if let end = meta.end { status["end"] = end }
        status["loop"] = meta.loop
        status["localOnly"] = meta.localOnly == true
      }
    }
    return status
  }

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

  private func requestStart(_ args: [String: Any], _ reply: @escaping FlutterResult) {
    guard started == nil, pendingStart == nil else {
      fail(reply, "busy")
      return
    }
    pendingArgs = args
    switch locations.authorizationStatus {
    case .notDetermined:
      pendingStart = reply
      locations.requestWhenInUseAuthorization()
    case .authorizedAlways, .authorizedWhenInUse:
      begin(reply, args)
    default:
      fail(reply, "permission")
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    switch manager.authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse:
      if let reply = pendingStart {
        pendingStart = nil
        begin(reply, pendingArgs)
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

  private func begin(_ reply: FlutterResult, _ args: [String: Any]) {
    guard locations.accuracyAuthorization == .fullAccuracy else {
      fail(reply, "accuracy")
      return
    }
    do {
      if let id = args["id"] as? String {
        // Resume: append to the same file, after the fixes it already has.
        let file = try savedFile(id: id)
        guard let meta = try? readMeta(file), !meta.completed else {
          fail(reply, "resume")
          return
        }
        let saved = try fixes(in: file)
        currentFile = file
        currentMeta = meta
        lastTime = saved.last?.time
        count = saved.count
      } else {
        let file = try directory().appendingPathComponent(UUID().uuidString + ".jsonl")
        // Excluded from backup; this class still allows appending once the phone locks.
        try Data().write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let route = args["route"] as? [String: Any]
        let meta = Meta(
          route: (route?["kind"] as? String).map { Meta.Route(kind: $0, ref: route?["ref"] as? String ?? "") },
          title: args["title"] as? String,
          end: (args["end"] as? [NSNumber])?.map(\.doubleValue),
          loop: args["loop"] as? Bool ?? false,
          completed: false,
          localOnly: true,
          created: Date()
        )
        try writeMeta(meta, for: file)
        currentFile = file
        currentMeta = meta
        lastTime = nil
        count = 0
      }
      started = Date()
      lastSaved = nil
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
    if let file = currentFile {
      // A resumed recording already has points, so count is never 0 for it.
      if error == nil, count == 0 {
        try? files.removeItem(at: file)
        try? files.removeItem(at: metaFile(file))
      }
    }
    started = nil
    currentFile = nil
    currentMeta = nil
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
    var nextSaved = lastSaved
    var added = 0
    do {
      for location in samples {
        guard location.timestamp >= started,
              nextTime.map({ location.timestamp > $0 }) ?? true,
              location.horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(location.coordinate),
              nextSaved.map({ location.distance(from: $0) >= Self.stepM }) ?? true else { continue }
        let altitude = location.verticalAccuracy >= 0 && location.altitude.isFinite
          ? location.altitude : nil
        let fix = Fix(
          lat: location.coordinate.latitude, lon: location.coordinate.longitude,
          elevation: altitude, speed: location.speed >= 0 ? location.speed : nil,
          time: location.timestamp
        )
        batch.append(try encoder.encode(fix))
        batch.append(0x0A)
        nextTime = location.timestamp
        nextSaved = location
        added += 1
      }
      guard added > 0 else { return }
      let handle = try FileHandle(forWritingTo: file)
      defer { try? handle.close() }
      try handle.seekToEnd()
      try handle.write(contentsOf: batch)
      try handle.synchronize()
      lastTime = nextTime
      lastSaved = nextSaved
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

  private func metaFile(_ file: URL) -> URL {
    file.deletingPathExtension().appendingPathExtension("json")
  }

  private func readMeta(_ file: URL) throws -> Meta {
    try decoder.decode(Meta.self, from: Data(contentsOf: metaFile(file)))
  }

  private func writeMeta(_ meta: Meta, for file: URL) throws {
    try encoder.encode(meta).write(
      to: metaFile(file), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    )
  }

  private func list() throws -> [[String: Any]] {
    let urls = try files.contentsOfDirectory(at: directory(), includingPropertiesForKeys: nil)
    var rows: [[String: Any]] = []
    for file in urls where file.pathExtension == "jsonl" && file != currentFile {
      let points = try fixes(in: file)
      guard let first = points.first, let last = points.last else { continue }
      // Recordings from before route metadata have no sidecar: they can't be resumed.
      let meta = try? readMeta(file)
      var row: [String: Any] = [
        "id": file.deletingPathExtension().lastPathComponent,
        "started": first.time.timeIntervalSince1970,
        "seconds": last.time.timeIntervalSince(first.time),
        "points": points.count,
        "completed": meta?.completed ?? true,
        // A damaged sidecar must never opt a new recording into upload.
        "localOnly": meta?.localOnly == true || (meta == nil && files.fileExists(atPath: metaFile(file).path)),
      ]
      if let route = meta?.route { row["route"] = ["kind": route.kind, "ref": route.ref] }
      if let title = meta?.title { row["title"] = title }
      rows.append(row)
    }
    return rows.sorted { ($0["started"] as? Double ?? 0) > ($1["started"] as? Double ?? 0) }
  }

  private func recordingFile(id: String?) throws -> URL {
    guard let id, let uuid = UUID(uuidString: id) else { throw CocoaError(.fileReadInvalidFileName) }
    return try directory().appendingPathComponent(uuid.uuidString + ".jsonl")
  }

  /// Names recording [id] (the running one too) [title]; the hiker chose it, Flutter checked it.
  private func rename(id: String?, title: String?) throws {
    let file = try recordingFile(id: id)
    guard let title, files.fileExists(atPath: file.path) else {
      throw CocoaError(.fileNoSuchFile)
    }
    if file == currentFile, var meta = currentMeta {
      meta.title = title
      try writeMeta(meta, for: file)
      currentMeta = meta
      channel.invokeMethod("changed", arguments: status)
      return
    }
    // Recordings from before route metadata have no sidecar: they get one, still not resumable.
    var meta = files.fileExists(atPath: metaFile(file).path) ? try readMeta(file) : Meta(
      route: nil, title: nil, end: nil, loop: false, completed: true, created: Date()
    )
    meta.title = title
    try writeMeta(meta, for: file)
  }

  /// A finished (not running) recording's file.
  private func savedFile(id: String?) throws -> URL {
    let file = try recordingFile(id: id)
    guard file != currentFile else { throw CocoaError(.fileReadNoPermission) }
    return file
  }

  /// Fixes from index [from] on, also of the running recording, for drawing as it grows.
  private func points(id: String?, from: Int) throws -> [[String: Any]] {
    let all = try fixes(in: recordingFile(id: id))
    return all.dropFirst(max(0, from)).map { fix in
      var row: [String: Any] = [
        "lat": fix.lat, "lon": fix.lon, "time": fix.time.timeIntervalSince1970,
      ]
      if let elevation = fix.elevation { row["elevation"] = elevation }
      if let speed = fix.speed { row["speed"] = speed }
      return row
    }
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
