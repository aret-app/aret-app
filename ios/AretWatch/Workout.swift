import CoreLocation
import HealthKit
import SwiftUI

@MainActor
final class Workout: NSObject, ObservableObject {
  @Published private(set) var hike: Hike?
  @Published var summary: Hike?
  @Published var busy = true
  @Published var notice: String?
  @Published var position: CLLocation?
  @Published var heart: (Double, Date)?
  @Published var energy: Double?
  @Published var steps: Double?
  @Published var oxygen: (Double, Date)?
  @Published var healthResult = ""
  @Published var pending = 0
  @Published var italian = false
  @Published var deniedGPS = false
  private let health = HKHealthStore()
  private let gps = CLLocationManager()
  private var session: HKWorkoutSession?
  private var builder: HKLiveWorkoutBuilder?
  private var journal: HikeJournal?

  private var sos = false
  private var foreground = false
  @Published var connected = false
  @Published var warning: Companion.Packet = [:]
  @Published var peer: Live?
  @Published var trace = [Geo]()
  @Published var incoming: Trail?
  var current: Hike? { hike ?? peer?.hike }
  func visible(_ value: Bool) {
    foreground = value
    updateLocation()
  }
  private func broadcast(_ state: Hike, ended: Bool = false, force: Bool = true) {
    link.publish(state, route: state.trailID, title: state.trailTitle, ended: ended, force: force)
  }
  private func syncPeer() {
    guard hike == nil else { return }
    let next = link.remote
    if next?.ended == true {
      if peer?.hike.id == next?.hike.id { notice = text("Ended on iPhone", "Terminata su iPhone") }
      peer = nil
    } else {
      if peer?.hike.id != next?.hike.id {
        trace = []
        if next != nil { summary = nil }
      }
      peer = next
      if let p = next?.hike.last { append(Geo(p.lon, p.lat)) }
    }
    updateLocation()
  }
  private func append(_ point: Geo) {
    if trace.last != point { trace.append(point) }
    if trace.count > 3000 { trace = stride(from: 0, to: trace.count, by: 2).map { trace[$0] } }
  }
  func remote(_ action: String) {
    guard let peer else { return }
    link.command(action, frame: peer) { [weak self] answer in
      guard let self else { return }
      if answer["accepted"] as? Bool != true {
        self.notice = self.text("Not confirmed. Check iPhone.", "Non confermato. Controlla iPhone.")
      }
    }
  }
  private let link = Companion.shared

  func text(_ en: String, _ it: String) -> String { italian ? it : en }
  var paused: Bool { current?.runningSince == nil }
  var recoveredOnly: Bool { session == nil && hike != nil }

  override init() {
    super.init()
    gps.delegate = self
    gps.activityType = .fitness
    gps.desiredAccuracy = kCLLocationAccuracyBest
    gps.distanceFilter = 5
    link.onWeather = { [weak self] in self?.warning = $0 }
    link.onChange = { [weak self] in self?.refresh() }
    link.selected = { [weak self] in self?.incoming = $0 }
    link.remoteChanged = { [weak self] in self?.syncPeer() }
    link.control = { [weak self] action in
      guard let self, !self.busy, self.hike != nil, action == "finish" || self.session != nil else {
        return false
      }
      if action == "finish" { self.finish() } else { self.toggle() }
      return true
    }
    link.start()
    do {
      let store = HikeJournal(directory: try privateFolder("hikes"))
      journal = store
      refresh()
      hike = try store.restore()
      if hike != nil {
        link.recording(true)
        Task { await recover() }
      } else {
        busy = false
      }
    } catch { notice = text("Storage unavailable", "Archivio non disponibile") }
  }

  func refresh() {
    connected = link.reachable
    let preferred = UserDefaults.standard.string(forKey: "language") ?? ""
    italian =
      (["it", "en"].contains(preferred)
        ? preferred : Bundle.preferredLocalizations(from: ["en", "it"]).first) == "it"
    if let journal, let waiting = try? journal.waiting(excluding: []) { pending = waiting.count }
  }

  var unassigned: [String] {
    guard !link.scope.isEmpty, let journal, let files = try? journal.waiting(excluding: []) else {
      return []
    }
    return files.map { $0.deletingPathExtension().lastPathComponent }.filter {
      (UserDefaults.standard.string(forKey: "owner-" + $0) ?? "").isEmpty
    }
  }
  func assignPending() {
    for id in unassigned { UserDefaults.standard.set(link.scope, forKey: "owner-" + id) }
    link.refresh()
    refresh()
  }
  var awaitingPhone: Bool {
    guard let summary, let journal else { return false }
    return FileManager.default.fileExists(atPath: journal.pending(summary.id).path)
  }

  private func attach(_ workout: HKWorkoutSession) {
    session = workout
    workout.delegate = self
    let live = workout.associatedWorkoutBuilder()
    let source = HKLiveWorkoutDataSource(
      healthStore: health, workoutConfiguration: workout.workoutConfiguration)
    source.enableCollection(for: HKQuantityType(.stepCount), predicate: nil)
    live.dataSource = source
    live.delegate = self
    builder = live
  }

  private func recover() async {
    defer { busy = false }
    if let journal {
      try? await journal.forEachFix { fix in
        self.append(Geo(fix.coordinate.longitude, fix.coordinate.latitude))
      }
    }
    if let workout = try? await health.recoverActiveWorkoutSession(),
      workout.state == .running || workout.state == .paused
    {
      attach(workout)
      workout.startMirroringToCompanionDevice { _, _ in }
      transition(running: workout.state == .running, date: Date())
    } else {
      // Do not count unobserved time after an unrecoverable interruption.
      transition(running: false, date: hike?.last?.time ?? hike?.started ?? Date())
      notice = text(
        "Interrupted. Finish to keep your GPS track.",
        "Interrotta. Termina per conservare la traccia GPS.")
    }
  }

  func start(trail: Trail? = nil) async {
    guard !busy, hike == nil, let journal else { return }
    if link.peerActive {
      notice = text("Already recording on iPhone", "Registrazione attiva su iPhone")
      return
    }
    busy = true
    defer { busy = false }
    notice = nil
    heart = nil
    energy = nil
    steps = nil
    oxygen = nil
    trace = []
    healthResult = ""
    let workout = HKObjectType.workoutType()
    let route = HKSeriesType.workoutRoute()
    let reads: Set<HKObjectType> = [
      HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.stepCount),
      HKQuantityType(.oxygenSaturation), HKQuantityType(.distanceWalkingRunning),
    ]
    guard HKHealthStore.isHealthDataAvailable() else {
      notice = text("Health unavailable on this device", "Salute non disponibile sul dispositivo")
      return
    }
    var stage = text("Health permissions", "Permessi Salute")
    do {
      try await health.requestAuthorization(toShare: [workout, route], read: reads)
      try RecordingAccess.check(
        workoutAllowed: health.authorizationStatus(for: workout) == .sharingAuthorized,
        peerActive: link.peerActive)
      let account = link.scope
      guard await link.reserve(), !link.peerActive, account == link.scope else {
        throw TrailError.busy
      }
      stage = text("Health workout", "Allenamento Salute")
      let config = HKWorkoutConfiguration()
      config.activityType = .hiking
      config.locationType = .outdoor
      let live = try HKWorkoutSession(healthStore: health, configuration: config)
      attach(live)
      var state = Hike(start: Date())
      state.account = link.scope
      state.trailID = trail?.id
      state.trailTitle = trail?.title
      guard let builder else { throw TrailError.busy }
      stage = text("Local storage. Check free space", "Archivio locale. Controlla lo spazio")
      try journal.write(state)
      stage = text("Health data collection", "Raccolta dati Salute")
      hike = state
      link.recording(true)
      live.startActivity(with: state.started)
      try await builder.beginCollection(at: state.started)
      guard session === live else { return }
      do { try await builder.addMetadata([HKMetadataKeyExternalUUID: state.id.uuidString]) } catch {
        notice = text(
          "Health ID unavailable. GPS active.", "ID Salute non disponibile. GPS attivo.")
      }
      live.startMirroringToCompanionDevice { _, _ in }
      if let hike { broadcast(hike) }
      updateLocation()
    } catch TrailError.denied {
      notice = text(
        "Allow ARET to write Workouts in Health, then retry.",
        "Autorizza ARET a scrivere Allenamenti in Salute, poi riprova.")
    } catch TrailError.busy where session == nil {
      notice = text("Already recording on iPhone", "Registrazione attiva su iPhone")
    } catch {
      if let hike { broadcast(hike, ended: true) }
      let old = session
      session = nil
      builder?.discardWorkout()
      builder = nil
      old?.end()
      if hike?.count == 0 {
        try? FileManager.default.removeItem(at: journal.active)
        hike = nil
        updateLocation()
      }
      if hike != nil { transition(running: false, date: Date()) }
      link.recording(hike != nil)
      let reason = error as NSError
      notice = stage + " · \(reason.domain) \(reason.code)\n" + reason.localizedDescription
    }
  }

  func toggle() {
    if peer != nil {
      remote(paused ? "resume" : "pause")
      return
    }
    guard !busy, let session else { return }
    if paused { session.resume() } else { session.pause() }
  }

  private func transition(running: Bool, date: Date) {
    guard var state = hike else { return }
    if running {
      state.resume(date)
    } else {
      state.pause(date)
      heart = nil
    }
    hike = state
    broadcast(state)
    do { try journal?.write(state) } catch { storageError() }
    updateLocation()
  }

  private func storageError() {
    if !paused { session?.pause() }
    notice = text("Write failed. Check free space.", "Scrittura fallita. Controlla lo spazio.")
  }

  func finish() {
    if peer != nil {
      remote("finish")
      return
    }
    guard !busy, hike != nil else { return }
    busy = true
    if let session, session.state != .ended {
      session.end()
    } else {
      Task { await finalize(Date()) }
    }
  }

  private func finalize(_ date: Date) async {
    guard let journal, var state = hike else { return }

    busy = true
    state.pause(date)
    hike = state
    updateLocation()
    try? journal.write(state)
    let live = builder
    session = nil
    builder = nil
    if let live, state.count == 0 {
      live.discardWorkout()
      healthResult = text("No samples saved", "Nessun campione salvato")
    } else if let live {
      do {
        try await live.endCollection(at: date)
        if let result = try await live.finishWorkout() {
          healthResult = text("Workout in Health", "Allenamento in Salute")
          if state.count > 0
            && health.authorizationStatus(for: HKSeriesType.workoutRoute()) == .sharingAuthorized
          {
            do { try await saveRoute(for: result, from: journal) } catch {
              healthResult = text(
                "Health workout without route", "Allenamento in Salute senza traccia")
            }
          }
          await latestOxygen(from: state.started, to: date)
        } else {
          healthResult = text("Health save unconfirmed", "Salvataggio Salute non confermato")
        }
      } catch {
        healthResult = text("Health save unconfirmed", "Salvataggio Salute non confermato")
      }
    }
    do {
      if let title = state.trailTitle, let route = state.trailID {
        UserDefaults.standard.set(
          ["title": title, "route": route], forKey: "trail-" + state.id.uuidString)
      }
      UserDefaults.standard.set(state.account ?? "", forKey: "owner-" + state.id.uuidString)
      _ = try journal.finish(state)
      if healthResult.isEmpty {
        healthResult = text("Health save unconfirmed", "Salvataggio Salute non confermato")
      }
      broadcast(state, ended: true)
      summary = state
      hike = nil
      updateLocation()
      notice = nil
      link.recording(false)
      refresh()
    } catch { storageError() }
    busy = false
  }

  private func saveRoute(for workout: HKWorkout, from journal: HikeJournal) async throws {
    let route = HKWorkoutRouteBuilder(healthStore: health, device: .local())
    var batch = [CLLocation]()
    try await journal.forEachFix { fix in
      batch.append(fix)
      if batch.count == 250 {
        try await route.insertRouteData(batch)
        batch.removeAll(keepingCapacity: true)
      }
    }
    if !batch.isEmpty { try await route.insertRouteData(batch) }
    _ = try await route.finishRoute(with: workout, metadata: nil)
  }

  private func latestOxygen(from start: Date, to end: Date) async {
    let predicate = HKQuery.predicateForSamples(
      withStart: start, end: end, options: [.strictStartDate, .strictEndDate])
    let query = HKSampleQueryDescriptor(
      predicates: [.quantitySample(type: HKQuantityType(.oxygenSaturation), predicate: predicate)],
      sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
    if let sample = try? await query.result(for: health).first {
      oxygen = (sample.quantity.doubleValue(for: .percent()) * 100, sample.startDate)
    }
  }

  func emergency(_ visible: Bool) {
    sos = visible
    updateLocation()
  }
  private func updateLocation() {
    deniedGPS = [.denied, .restricted].contains(gps.authorizationStatus)
    let allowed = !deniedGPS && gps.authorizationStatus != .notDetermined
    let recording = hike?.runningSince != nil
    let browsing = foreground && peer == nil && hike == nil && summary == nil
    if RecordingAccess.useGPS(recording: recording, emergency: sos || browsing, authorized: allowed)
    {
      gps.allowsBackgroundLocationUpdates = recording
      gps.startUpdatingLocation()
    } else {
      gps.stopUpdatingLocation()
      gps.allowsBackgroundLocationUpdates = false
      if (recording || sos || browsing) && gps.authorizationStatus == .notDetermined {
        gps.requestWhenInUseAuthorization()
      }
    }
  }
}

extension Workout: CLLocationManagerDelegate {
  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    Task { @MainActor in updateLocation() }
  }
  nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    Task { @MainActor in position = nil }
  }
  nonisolated func locationManager(
    _ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]
  ) {
    Task { @MainActor in
      for loc in locations
      where CLLocationCoordinate2DIsValid(loc.coordinate) && loc.horizontalAccuracy >= 0
        && loc.horizontalAccuracy.isFinite && loc.timestamp <= Date().addingTimeInterval(5)
      {
        if loc.timestamp >= (position?.timestamp ?? .distantPast) { position = loc }
        guard var state = hike, let journal else { continue }
        let fix = TrailPoint(
          lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
          elevation: loc.verticalAccuracy >= 0 ? loc.altitude : nil, time: loc.timestamp)
        let distance =
          state.last.map { loc.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lon)) }
          ?? 0
        guard state.add(fix, accuracy: loc.horizontalAccuracy, distance: distance) else { continue }
        do {
          try journal.write(state, location: loc)
          hike = state
          append(Geo(fix.lon, fix.lat))
          broadcast(state, force: state.count == 1)
        } catch {
          storageError()
          break
        }
      }
    }
  }
}

extension Workout: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
  nonisolated func workoutSession(
    _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
    from fromState: HKWorkoutSessionState, date: Date
  ) {
    Task { @MainActor in
      guard session === workoutSession else { return }
      switch toState {
      case .paused: transition(running: false, date: date)
      case .running: transition(running: true, date: date)
      case .ended: await finalize(date)
      default: break
      }
    }
  }
  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error)
  {
    Task { @MainActor in
      guard session === workoutSession else { return }
      session = nil
      builder = nil
      transition(running: false, date: Date())
      busy = false
      notice = text(
        "Workout interrupted. Finish to save GPS.",
        "Allenamento interrotto. Termina per salvare il GPS.")
    }
  }
  nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
  nonisolated func workoutBuilder(
    _ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>
  ) {
    Task { @MainActor in
      guard builder === workoutBuilder else { return }
      for case let type as HKQuantityType in types {
        guard let stats = workoutBuilder.statistics(for: type) else { continue }
        switch type {
        case HKQuantityType(.heartRate):
          if let value = stats.mostRecentQuantity(),
            let interval = stats.mostRecentQuantityDateInterval()
          {
            heart = (value.doubleValue(for: .count().unitDivided(by: .minute())), interval.end)
          }
        case HKQuantityType(.activeEnergyBurned):
          energy = stats.sumQuantity()?.doubleValue(for: .kilocalorie())
        case HKQuantityType(.stepCount): steps = stats.sumQuantity()?.doubleValue(for: .count())
        default: break
        }
      }
    }
  }
}
