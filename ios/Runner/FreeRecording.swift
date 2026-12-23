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
    let created: Date
  }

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
  private var count = 0
  private var live: Hike?
  private var resumed = false
  private func broadcast(_ state: Hike, ended: Bool = false, force: Bool = true) {
    Companion.shared.publish(
      state, route: state.trailID, title: state.trailTitle, ended: ended, force: force)
  }
  private func command(_ action: String) -> Bool {
    guard var state = live, let file = currentFile else { return false }
    switch action {
    case "pause":
      locations.stopUpdatingLocation()
      state.pause(Date())
    case "resume":
      state.resume(Date())
      locations.startUpdatingLocation()
    case "finish":
      if count > 0, var meta = currentMeta {
        meta.completed = true
        do { try writeMeta(meta, for: file) } catch { return false }
      }
      stop(completed: true)
      return true
    default: return false
    }
    WatchBridge.shared.event(paused: state.runningSince == nil, at: Date())
    live = state
    broadcast(state)
    channel.invokeMethod("changed", arguments: status)
    return true
  }

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app.aret/free_recording", binaryMessenger: messenger)
    super.init()
    Companion.shared.control = { [weak self] in self?.command($0) ?? false }
    Companion.shared.onChange = { [weak self] in
      self?.channel.invokeMethod("watchImported", arguments: nil)
    }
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
        self.stop(completed: completed)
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
      }
    }
    return status
  }

  private func fail(_ result: FlutterResult, _ code: String) {
    result(FlutterError(code: code, message: nil, details: nil))
  }

  private func directory() throws -> URL {
    try privateFolder("private-recordings")
  }

  private func requestStart(_ args: [String: Any], _ reply: @escaping FlutterResult) {
    guard !Companion.shared.peerActive, started == nil, pendingStart == nil else {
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
    guard !Companion.shared.peerActive else {
      fail(reply, "busy")
      return
    }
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
        try Data().write(
          to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let route = args["route"] as? [String: Any]
        let meta = Meta(
          route: (route?["kind"] as? String).map {
            Meta.Route(kind: $0, ref: route?["ref"] as? String ?? "")
          },
          title: args["title"] as? String,
          end: (args["end"] as? [NSNumber])?.map(\.doubleValue),
          loop: args["loop"] as? Bool ?? false,
          completed: false,
          created: Date()
        )
        try writeMeta(meta, for: file)
        currentFile = file
        currentMeta = meta
        lastTime = nil
        count = 0
      }
      resumed = args["id"] != nil
      started = Date()
      if let file = currentFile,
        let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent)
      {
        var state = Hike(start: Date(), id: id)
        state.account = Companion.shared.scope
        if let route = currentMeta?.route { state.trailID = route.kind + ":" + route.ref }
        state.trailTitle = currentMeta?.title
        live = state
        broadcast(state)
        WatchBridge.shared.wake()
      }
      locations.allowsBackgroundLocationUpdates = true
      Companion.shared.recording(true)
      locations.startUpdatingLocation()
      reply(status)
    } catch {
      fail(reply, "storage")
    }
  }

  private func stop(error: String? = nil, completed: Bool = false) {
    locations.stopUpdatingLocation()
    locations.allowsBackgroundLocationUpdates = false
    if let file = currentFile {
      // A resumed recording already has points, so count is never 0 for it.
      if error == nil, count == 0 {
        try? files.removeItem(at: file)
        try? files.removeItem(at: metaFile(file))
      }
    }
    if var state = live {
      let end = Date()
      state.pause(end)
      if completed && !resumed { WatchBridge.shared.export(state, end: end) }
      broadcast(state, ended: true)
      live = nil
    }
    Companion.shared.recording(false)
    started = nil
    currentFile = nil
    currentMeta = nil
    var update = status
    if let error { update["error"] = error }
    channel.invokeMethod("changed", arguments: update)
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations fixes: [CLLocation]) {
    guard let file = currentFile, let started, live?.runningSince != nil else { return }
    // Ignore cached fixes from before Start, invalid locations and duplicates. Don't
    // invent zero elevation when the receiver has no valid vertical measurement.
    let samples = fixes.sorted { $0.timestamp < $1.timestamp }
    var batch = Data()
    var nextTime = lastTime
    var draft = live
    var added = 0
    do {
      for location in samples {
        guard location.timestamp >= (live?.runningSince ?? started),
          nextTime.map({ location.timestamp > $0 }) ?? true,
          location.horizontalAccuracy >= 0,
          CLLocationCoordinate2DIsValid(location.coordinate)
        else { continue }
        let altitude =
          location.verticalAccuracy >= 0 && location.altitude.isFinite
          ? location.altitude : nil
        let fix = Fix(
          lat: location.coordinate.latitude, lon: location.coordinate.longitude,
          elevation: altitude, speed: location.speed >= 0 ? location.speed : nil,
          time: location.timestamp
        )
        let distance =
          draft?.last.map {
            location.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lon))
          } ?? 0
        _ = draft?.add(
          TrailPoint(lat: fix.lat, lon: fix.lon, elevation: altitude, time: fix.time),
          accuracy: location.horizontalAccuracy, distance: distance)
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
      live = draft
      if let draft { broadcast(draft, force: draft.count == 1) }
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
      let binding = file.deletingPathExtension().appendingPathExtension("account")
      if files.fileExists(atPath: binding.path),
        try String(contentsOf: binding, encoding: .utf8) != Companion.shared.scope
      {
        continue
      }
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
      ]
      if let route = meta?.route { row["route"] = ["kind": route.kind, "ref": route.ref] }
      if let title = meta?.title { row["title"] = title }
      rows.append(row)
    }
    return rows.sorted { ($0["started"] as? Double ?? 0) > ($1["started"] as? Double ?? 0) }
  }

  private func recordingFile(id: String?) throws -> URL {
    guard let id, let uuid = UUID(uuidString: id) else {
      throw CocoaError(.fileReadInvalidFileName)
    }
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
    var meta =
      (try? readMeta(file))
      ?? Meta(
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
    gpx +=
      "<gpx version=\"1.1\" creator=\"ARET\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><trkseg>\n"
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
