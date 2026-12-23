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
  var peerActive: Bool {
    guard WCSession.isSupported() else { return false }
    let link = WCSession.default
    return link.activationState == .activated && link.isReachable
      && link.receivedApplicationContext["recording"] as? Bool == true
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
  #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionWatchStateDidChange(_ session: WCSession) {
      DispatchQueue.main.async { self.refresh() }
    }
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
      guard let key = file.metadata?["hikeV1"] as? String, let id = UUID(uuidString: key),
        let count = file.metadata?["count"] as? Int
      else { return }
      do {
        let data = try Data(contentsOf: file.fileURL, options: .mappedIfSafe)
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
          let count = try Data(contentsOf: file, options: .mappedIfSafe).split(separator: 10).count
          session.transferFile(file, metadata: ["hikeV1": key, "count": count])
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
    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?)
    {
      if error != nil { DispatchQueue.main.async { self.later() } }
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
        self.delay = 60
        self.onChange()
      }
    }
  #endif
}
