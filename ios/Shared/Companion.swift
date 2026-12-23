import Foundation
import WatchConnectivity

// No phone API session, secrets or HealthKit objects are part of this protocol.
final class Companion: NSObject, WCSessionDelegate {
  static let shared = Companion()
  private var active = false
  private var phoneLanguage: String {
    UserDefaults.standard.string(forKey: "flutter.ui.language") ?? ""
  }
  var activated: (() -> Void)?
  var onChange: () -> Void = {}
  typealias Packet = [String: Any]
  typealias Reply = (Packet) -> Void
  var request: (Packet, @escaping Reply) -> Void = { _, reply in reply([:]) }
  var remoteChanged: () -> Void = {}
  var control: (String) -> Bool = { _ in false }
  var selected: (Trail) -> Void = { _ in }
  private let defaults = UserDefaults.standard
  var scope: String { defaults.string(forKey: "pairScope") ?? "" }
  var reachable: Bool {
    WCSession.isSupported() && WCSession.default.activationState == .activated
      && WCSession.default.isReachable
  }
  private(set) var remote: Live?
  private var own: Live?
  private var selection: Data?
  private var token: String?
  private var consumed: String?
  private var lastCommand: (Int, String)?
  private var acknowledgedSelection: String?
  private var receivedTrail: URL? {
    try? privateFolder("incoming").appendingPathComponent("accepted.json")
  }
  private var reservedUntil = Date.distantPast
  var confirmed: UUID?
  var weather: Packet?
  var onWeather: (Packet) -> Void = { _ in }
  private var queuedSelection: String?
  private var lastSent = Date.distantPast
  var peerActive: Bool { remote?.ended == false || reservedUntil > Date() }
  // Serialize connected starts on the phone. A disconnected Watch remains autonomous.
  func reserve() async -> Bool {
    guard reachable else { return !peerActive }
    return await withCheckedContinuation { continuation in
      send(["reserve": true]) { response in
        continuation.resume(returning: response["allowed"] as? Bool ?? !self.reachable)
      }
    }
  }
  func changeScope(_ value: String) {
    guard scope != value else { return }
    remote = nil
    weather = nil
    onWeather([:])
    confirmed = nil
    selection = nil
    token = nil
    consumed = nil
    if let receivedTrail { try? FileManager.default.removeItem(at: receivedTrail) }
    acknowledgedSelection = nil
    reservedUntil = .distantPast
    // Setting defaults may synchronously trigger refresh. Discard the previous
    // identity's geometry and warnings before publishing the new binding.
    defaults.set(value, forKey: "pairScope")
    remoteChanged()
    refresh()
  }
  func publish(
    _ hike: Hike, route: String?, title: String?, ended: Bool = false, force: Bool = true
  ) {
    guard force || Date().timeIntervalSince(lastSent) >= 5 else { return }
    lastSent = Date()
    let version = defaults.integer(forKey: "ownerRev") + 1
    defaults.set(version, forKey: "ownerRev")
    own = Live(
      hike: hike, revision: version, ended: ended, route: route, title: title,
      scope: hike.account ?? scope, sent: lastSent)
    refresh()
    if let frame = own, frame.scope == scope, let bytes = try? JSONEncoder().encode(frame),
      reachable
    {
      send(["live": bytes]) { ack in
        if let key = ack["applied"] as? String, key == frame.hike.id.uuidString,
          ack["revision"] as? Int == frame.revision
        {
          self.confirmed = frame.hike.id
          self.remoteChanged()
        }
      }
    }
    remoteChanged()
  }
  var local: Live? { own }
  func select(_ trail: Trail) {
    guard trail.navigable, let data = try? JSONEncoder().encode(trail) else {
      return
    }
    selection = data
    token = UUID().uuidString
    refresh()
  }
  func send(_ packet: Packet, completion: @escaping Reply) {
    guard reachable else {
      completion([:])
      return
    }
    var message = packet
    let current = scope
    message["scope"] = current
    var pending = true
    let finish: Reply = { response in
      DispatchQueue.main.async {
        guard pending else { return }
        pending = false
        completion(current == self.scope ? response : [:])
      }
    }
    WCSession.default.sendMessage(message, replyHandler: finish, errorHandler: { _ in finish([:]) })
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) { finish([:]) }
  }
  func command(_ action: String, frame: Live, reply: @escaping Reply) {
    let message: Packet = [
      "cmd": action, "id": frame.hike.id.uuidString, "rev": frame.revision, "scope": scope,
    ]
    if frame.hike.id == own?.hike.id {
      receive(message, reply: reply)
    } else {
      send(message, completion: reply)
    }
  }
  private func receive(_ packet: Packet, reply: @escaping Reply) {
    guard packet["scope"] as? String == scope else {
      reply([:])
      return
    }
    if packet["reserve"] != nil {
      let allowed = !active && !peerActive
      if allowed { reservedUntil = Date().addingTimeInterval(30) }
      reply(["allowed": allowed])
      return
    }
    if packet["live"] != nil {
      ingest(packet)
      if let remote {
        reply(["applied": remote.hike.id.uuidString, "revision": remote.revision])
      } else {
        reply([:])
      }
      return
    }
    if let action = packet["cmd"] as? String {
      guard let own, own.scope == scope,
        own.permits(packet["id"] as? String ?? "", packet["rev"] as? Int ?? -1, action)
      else {
        reply([:])
        return
      }
      if let previous = lastCommand, previous.0 == own.revision {
        reply(["accepted": previous.1 == action])
        return
      }
      guard control(action) else {
        reply([:])
        return
      }
      lastCommand = (own.revision, action)
      reply(["accepted": true])  // The new state is authoritative, never this transport ACK.
    } else {
      request(packet, reply)
    }
  }
  func session(
    _ session: WCSession, didReceiveMessage message: Packet, replyHandler: @escaping Reply
  ) {
    DispatchQueue.main.async { self.receive(message, reply: replyHandler) }
  }
  private func ingest(_ context: Packet) {
    guard context["scope"] as? String == scope else { return }
    if let data = context["live"] as? Data,
      let frame = try? JSONDecoder().decode(Live.self, from: data),
      frame.scope == scope, remote?.accepts(frame) ?? true
    {
      reservedUntil = .distantPast
      remote = frame
      remoteChanged()
    }
    if let token = context["token"] as? String, context["trail"] == nil, token != consumed,
      let url = try? privateFolder("incoming").appendingPathComponent(token),
      UUID(uuidString: token) != nil, let data = try? Data(contentsOf: url)
    {
      try? FileManager.default.removeItem(at: url)
      ingest(["token": token, "trail": data, "scope": scope])
    }
    if let key = context["token"] as? String, key != consumed, context["trail"] == nil,
      let receivedTrail, let stored = try? Data(contentsOf: receivedTrail),
      let record = try? JSONSerialization.jsonObject(with: stored) as? [String: String],
      record["scope"] == scope, record["token"] == key,
      let encoded = record["geometry"], let geometry = Data(base64Encoded: encoded)
    {
      ingest(["token": key, "trail": geometry, "scope": scope])
    }
    if let ack = context["trailReceipt"] as? String, ack == token { acknowledgedSelection = ack }
    if let alert = context["weather"] as? Packet { onWeather(alert) }
    if let key = context["token"] as? String, key != consumed, let data = context["trail"] as? Data,
      let route = try? JSONDecoder().decode(Trail.self, from: data), route.navigable
    {
      if let receivedTrail {
        let record = ["scope": scope, "token": key, "geometry": data.base64EncodedString()]
        do {
          try JSONSerialization.data(withJSONObject: record).write(
            to: receivedTrail, options: protectedWrite)
          consumed = key
        } catch {
          selected(route)
          return
        }
      }
      selected(route)
      refresh()
    }
  }
  func start() {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    session.delegate = self
    session.activate()
    #if os(iOS)
      NotificationCenter.default.addObserver(
        self, selector: #selector(refresh), name: UserDefaults.didChangeNotification, object: nil)
    #endif
  }
  func recording(_ value: Bool) {
    active = value
    refresh()
  }
  @objc func refresh() {
    guard Thread.isMainThread else {
      DispatchQueue.main.async { self.refresh() }
      return
    }
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    guard session.activationState == .activated else { return }
    var context: [String: Any] = ["recording": active]
    #if os(iOS)
      guard session.isPaired, session.isWatchAppInstalled else { return }
      context["language"] = phoneLanguage
    #else
      if let lang = session.receivedApplicationContext["language"] as? String,
        lang != UserDefaults.standard.string(forKey: "language")
      {
        UserDefaults.standard.set(lang, forKey: "language")
      }
    #endif
    context["scope"] = scope
    if let weather { context["weather"] = weather }
    if own == nil, let bytes = session.applicationContext["live"] as? Data,
      let saved = try? JSONDecoder().decode(Live.self, from: bytes), saved.scope == scope
    {
      if saved.ended || active {
        own = saved
      } else {
        // Native process ended without an explicit stop. Prevent the peer
        // from showing an active recorder after a cold launch.
        let rev = max(defaults.integer(forKey: "ownerRev"), saved.revision) + 1
        own = Live(
          hike: saved.hike, revision: rev, ended: true, route: saved.route, title: saved.title,
          scope: scope, sent: Date())
        defaults.set(rev, forKey: "ownerRev")
      }
    }
    if token == nil, session.applicationContext["scope"] as? String == scope,
      let saved = session.applicationContext["token"] as? String
    {
      context["token"] = saved
      context["trail"] = session.applicationContext["trail"]
    }
    if let own, own.scope == scope { context["live"] = try? JSONEncoder().encode(own) }
    if let consumed { context["trailReceipt"] = consumed }
    if let token, let selection {
      context["token"] = token
      if acknowledgedSelection == token {
        // Subsequent GPS frames only need the token once the peer has geometry.
      } else if selection.count < 45000 {
        context["trail"] = selection
      } else if queuedSelection != token,
        let dir = try? privateFolder("outgoing")
      {
        let file = dir.appendingPathComponent(token)
        do {
          try selection.write(to: file, options: protectedWrite)
          session.transferFile(file, metadata: ["selection": token, "scope": scope])
          queuedSelection = token
        } catch { context.removeValue(forKey: "token") }
      }
    }
    if !NSDictionary(dictionary: session.applicationContext).isEqual(to: context) {
      try? session.updateApplicationContext(context)
    }
    #if os(watchOS)
      sendPending()
    #endif
  }
  func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    DispatchQueue.main.async {
      self.refresh()
      self.onContext()
      self.activated?()
    }
  }
  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any])
  {
    DispatchQueue.main.async {
      self.refresh()
      self.onContext()
    }
  }
  private func onContext() {
    let context = WCSession.default.receivedApplicationContext
    #if os(watchOS)
      if let value = context["scope"] as? String { changeScope(value) }
    #endif
    ingest(context)
    remoteChanged()
    #if os(watchOS)
      onChange()
    #endif
  }
  func sessionReachabilityDidChange(_ session: WCSession) {
    DispatchQueue.main.async {
      self.refresh()
      self.onContext()
    }
  }
  func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
    if fileTransfer.file.metadata?["selection"] != nil {
      try? FileManager.default.removeItem(at: fileTransfer.file.fileURL)
      if error != nil {
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
          if self.token == fileTransfer.file.metadata?["selection"] as? String {
            self.token = UUID().uuidString
            self.refresh()
          }
        }
      }
      return
    }
    #if os(watchOS)
      if error != nil { DispatchQueue.main.async { self.later() } }
    #endif
  }
  func session(_ session: WCSession, didReceive file: WCSessionFile) {
    if let key = file.metadata?["selection"] as? String,
      let data = try? Data(contentsOf: file.fileURL)
    {
      let scope = file.metadata?["scope"] as? String ?? ""
      DispatchQueue.main.async {
        let packet: Packet = ["token": key, "trail": data, "scope": scope]
        if session.receivedApplicationContext["token"] as? String == key {
          self.ingest(packet)
        } else if UUID(uuidString: key) != nil, scope == self.scope,
          let dir = try? privateFolder("incoming")
        {
          if let urls = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)
          {
            for url in urls where UUID(uuidString: url.lastPathComponent) != nil {
              try? FileManager.default.removeItem(at: url)
            }
          }
          try? data.write(to: dir.appendingPathComponent(key), options: protectedWrite)
        }
      }
      return
    }
    #if os(iOS)
      importTrack(session, file)
    #endif
  }
  #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionWatchStateDidChange(_ session: WCSession) {
      DispatchQueue.main.async {
        self.refresh()
        self.remoteChanged()
      }
    }
    private func importTrack(_ session: WCSession, _ file: WCSessionFile) {
      guard file.metadata?["scope"] as? String == scope, !scope.isEmpty else {
        session.transferUserInfo(["retryV1": true])
        return
      }
      guard let key = file.metadata?["hikeV1"] as? String, let id = UUID(uuidString: key),
        let count = file.metadata?["count"] as? Int
      else { return }
      do {
        let data = try Data(contentsOf: file.fileURL, options: .mappedIfSafe)
        let directory = try privateFolder("private-recordings")
        let base = directory.appendingPathComponent(id.uuidString)
        if !FileManager.default.fileExists(atPath: base.appendingPathExtension("received").path) {
          try Data(scope.utf8).write(
            to: base.appendingPathExtension("account"), options: protectedWrite)
          if let meta = file.metadata?["meta"] as? Packet, let title = meta["title"] as? String,
            let ref = meta["route"] as? String
          {
            let parts = ref.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2, ["tour", "plan", "route"].contains(parts[0]) {
              let json: Packet = [
                "route": ["kind": parts[0], "ref": parts[1]], "title": title, "loop": false,
                "completed": true, "created": Date().timeIntervalSinceReferenceDate,
              ]
              try JSONSerialization.data(withJSONObject: json).write(
                to: base.appendingPathExtension("json"), options: protectedWrite)
            }
          }
        }
        let fresh = try PhoneInbox.accept(
          data, id: id, count: count, in: privateFolder("private-recordings"))
        session.transferUserInfo(["receivedV1": key])
        if fresh { DispatchQueue.main.async { self.onChange() } }
      } catch {
        // No receipt until the atomic local commit succeeds.
        session.transferUserInfo(["retryV1": key])
      }
    }
  #else
    private var retry: DispatchWorkItem?
    private var delay: TimeInterval = 60
    private func sendPending() {
      let session = WCSession.default
      let queued = Set(
        session.outstandingFileTransfers.compactMap { $0.file.metadata?["hikeV1"] as? String })
      do {
        let journal = HikeJournal(directory: try privateFolder("hikes"))
        for file in try journal.waiting(excluding: queued) {
          let key = file.deletingPathExtension().lastPathComponent
          guard !scope.isEmpty, let binding = defaults.string(forKey: "owner-" + key),
            binding == scope
          else { continue }
          let count = try Data(contentsOf: file, options: .mappedIfSafe).split(separator: 10).count
          var info: Packet = ["hikeV1": key, "count": count, "scope": binding]
          if let meta = defaults.dictionary(forKey: "trail-" + key) { info["meta"] = meta }
          session.transferFile(file, metadata: info)
        }
      } catch { later() }
    }
    private func later() {
      guard retry == nil else { return }
      let next = DispatchWorkItem {
        self.retry = nil
        self.refresh()
      }
      retry = next
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: next)
      delay = min(3600, delay * 2)
    }
    func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
      DispatchQueue.main.async {
        if info["retryV1"] != nil {
          self.later()
          return
        }
        guard let key = info["receivedV1"] as? String, let id = UUID(uuidString: key),
          let dir = try? privateFolder("hikes")
        else { return }
        let file = HikeJournal(directory: dir).pending(id)
        try? FileManager.default.removeItem(at: file)
        self.defaults.removeObject(forKey: "owner-" + key)
        self.defaults.removeObject(forKey: "trail-" + key)
        self.delay = 60
        self.onChange()
      }
    }
  #endif
}
