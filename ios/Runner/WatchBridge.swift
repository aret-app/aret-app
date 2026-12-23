import CryptoKit
import Flutter
import HealthKit
import MapLibre
import WatchConnectivity

// The same MapLibre process, URL filters, network session and offline cache as
// the Flutter platform view. No credentials in WC messages or snapshot styles.
final class WatchBridge {
  static let shared = WatchBridge()
  private let link = Companion.shared
  private var channel: FlutterMethodChannel?
  private var snapshotter: MLNMapSnapshotter?
  private var style: URL?
  private var selected: Trail?
  private let health = HKHealthStore()
  private var mirror: AnyObject?
  private var canShowSelection = false
  private var routeFromWatch = false
  private var lookupRevision = 0
  private var trackID: UUID?
  private var recent = [[Double]]()
  func prepare() {
    if #available(iOS 17.0, *), HKHealthStore.isHealthDataAvailable() {
      health.workoutSessionMirroringStartHandler = { [weak self] session in
        DispatchQueue.main.async {
          self?.mirror = session
          self?.update()
        }
      }
    }
  }
  private var events = [HKWorkoutEvent]()
  func event(paused: Bool, at date: Date) {
    events.append(
      HKWorkoutEvent(
        type: paused ? .pause : .resume, dateInterval: DateInterval(start: date, duration: 0),
        metadata: nil))
  }
  // Only for new phone-owned hikes. A resumed legacy file has no reliable
  // pause history, so never synthesize an entire workout from its last leg.
  func export(_ hike: Hike, end: Date) {
    guard hike.count > 0, HKHealthStore.isHealthDataAvailable(),
      health.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized,
      WCSession.isSupported(), WCSession.default.activationState == .activated,
      WCSession.default.isWatchAppInstalled
    else { return }
    let config = HKWorkoutConfiguration()
    config.activityType = .hiking
    config.locationType = .outdoor
    let builder = HKWorkoutBuilder(healthStore: health, configuration: config, device: .local())
    let pauses = events
    Task {
      do {
        try await builder.beginCollection(at: hike.started)
        try await builder.addMetadata([
          HKMetadataKeyExternalUUID: hike.id.uuidString,
          HKMetadataKeySyncIdentifier: hike.id.uuidString, HKMetadataKeySyncVersion: 1,
        ])
        if !pauses.isEmpty { try await builder.addWorkoutEvents(pauses) }
        try await builder.endCollection(at: end)
        _ = try await builder.finishWorkout()
      } catch { builder.discardWorkout() }
    }
  }
  func wake() {
    events = []
    guard WCSession.isSupported(), WCSession.default.activationState == .activated,
      WCSession.default.isWatchAppInstalled, HKHealthStore.isHealthDataAvailable()
    else { return }
    if health.authorizationStatus(for: HKObjectType.workoutType()) == .notDetermined {
      health.requestAuthorization(toShare: [HKObjectType.workoutType()], read: []) { _, _ in }
    }
    let configuration = HKWorkoutConfiguration()
    configuration.activityType = .hiking
    configuration.locationType = .outdoor
    health.startWatchApp(with: configuration) { _, _ in
      DispatchQueue.main.async { self.update() }
    }
  }
  func bind(_ messenger: FlutterBinaryMessenger) {
    let bridge = FlutterMethodChannel(name: "app.aret/watch", binaryMessenger: messenger)
    channel = bridge
    link.remoteChanged = { [weak self] in self?.update() }
    link.selected = { [weak self] trail in
      self?.canShowSelection = true
      self?.routeFromWatch = true
      self?.selected = trail
      self?.update()
    }
    link.request = { [weak self] packet, reply in
      guard let self, !self.link.scope.isEmpty else {
        reply([:])
        return
      }
      if let tile = packet["tile"] as? [Int] {
        self.render(tile, reply)
        return
      }
      let scope = self.link.scope
      self.lookupRevision += 1
      let revision = self.lookupRevision
      bridge.invokeMethod("lookup", arguments: packet) { answer in
        guard revision == self.lookupRevision, scope == self.link.scope,
          let json = answer as? String,
          let data = json.data(using: .utf8)
        else {
          reply([:])
          return
        }
        if let route = try? JSONDecoder().decode(Trail.self, from: data), route.navigable {
          self.canShowSelection = true
          self.routeFromWatch = true
          self.selected = route
          self.link.select(route)
          self.update()
          reply(["selected": true])
        } else if data.count < 45000 {
          reply(["rows": data])
        } else {
          reply([:])
        }
      }
    }
    bridge.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "account":
        let value = call.arguments as? String ?? ""
        let hash =
          value.isEmpty ? "" : Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
        if self.link.scope != hash {
          self.selected = nil
          self.recent = []
          self.trackID = nil
          self.style = nil
          self.link.changeScope(hash)
        }
        self.update()
      case "dismiss":
        self.canShowSelection = false
        self.update()
      case "weather":
        self.link.weather = call.arguments as? [String: Any]
        self.link.refresh()
      case "style":
        if let json = call.arguments as? String, let dir = try? privateFolder("watchStyle") {
          let url = dir.appendingPathComponent("style.json")
          do {
            try Data(json.utf8).write(to: url, options: protectedWrite)
            self.style = url
          } catch { self.style = nil }
        }
      case "select":
        self.lookupRevision += 1
        if let json = call.arguments as? String,
          let trail = try? JSONDecoder().decode(Trail.self, from: Data(json.utf8))
        {
          self.routeFromWatch = false
          self.selected = trail
          self.link.select(trail)
        }
      case "control":
        guard let args = call.arguments as? [String: Any], let frame = self.frame,
          let action = args["cmd"] as? String,
          frame.permits(args["id"] as? String ?? "", args["rev"] as? Int ?? -1, action)
        else {
          result(false)
          return
        }
        self.link.command(action, frame: frame) { result($0["accepted"] as? Bool ?? false) }
        return
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
  }
  private var frame: Live? {
    if let local = link.local, !local.ended { return local }
    if let remote = link.remote, !remote.ended { return remote }
    return nil
  }
  func update() {
    guard WCSession.isSupported(), WCSession.default.activationState == .activated,
      WCSession.default.isPaired, WCSession.default.isWatchAppInstalled
    else {
      channel?.invokeMethod("state", arguments: [String: Any]())
      return
    }
    var info: [String: Any] = ["reachable": link.reachable]
    if let frame, frame.scope == link.scope {
      canShowSelection = false
      let h = frame.hike
      info["id"] = h.id.uuidString
      info["rev"] = frame.revision
      info["title"] = frame.title ?? ""
      info["paused"] = h.runningSince == nil
      info["watch"] = frame.hike.id == link.remote?.hike.id
      info["seconds"] = Int(h.seconds(at: frame.sent))
      info["metres"] = Int(h.metres)
      info["count"] = h.count
      if trackID != h.id {
        trackID = h.id
        recent = []
      }
      if let p = h.last, recent.last != [p.lon, p.lat] { recent.append([p.lon, p.lat]) }
      if recent.count > 1500 {
        recent = stride(from: 0, to: recent.count, by: 2).map { recent[$0] }
      }
      info["track"] = recent
      info["confirmed"] = link.confirmed == h.id
    }
    if let selected,
      selected.id == frame?.route || (frame == nil && routeFromWatch && canShowSelection)
    {
      info["lines"] = selected.lines
      info["route"] = selected.title
      info["ref"] = selected.id
    }
    channel?.invokeMethod("state", arguments: info)
    if link.remote?.ended == true { mirror = nil }
  }
  private func render(_ tile: [Int], _ reply: @escaping Companion.Reply) {
    guard tile.count == 3, (9...16).contains(tile[0]), let style, snapshotter == nil else {
      reply([:])
      return
    }
    let side = pow(2.0, Double(tile[0]))
    let point = Geo.project((Double(tile[1]) + 0.5) / side, (Double(tile[2]) + 0.5) / side)
    guard (6...19).contains(point.lon), (35...48).contains(point.lat) else {
      reply([:])
      return
    }
    let camera = MLNMapCamera(
      lookingAtCenter: CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon),
      altitude: 1000, pitch: 0, heading: 0)
    let options = MLNMapSnapshotOptions(
      styleURL: style, camera: camera, size: CGSize(width: 256, height: 256))
    options.zoomLevel = Double(tile[0] - 1)
    options.scale = 1.5
    options.showsLogo = false
    options.showsAttribution = false  // Shown once in the watch viewport.
    let renderer = MLNMapSnapshotter(options: options)
    snapshotter = renderer
    renderer.start { [weak self] snapshot, error in
      self?.snapshotter = nil
      guard error == nil, let image = snapshot?.image else {
        reply([:])
        return
      }
      for quality: CGFloat in [0.85, 0.65, 0.45] {
        if let data = image.jpegData(compressionQuality: quality), data.count < 49000 {
          reply(["image": data])
          return
        }
      }
      reply([:])
    }
  }
}
