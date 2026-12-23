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
  private let link = Companion.shared

  func text(_ en: String, _ it: String) -> String { italian ? it : en }
  var paused: Bool { hike?.runningSince == nil }
  var recoveredOnly: Bool { session == nil && hike != nil }

  override init() {
    super.init()
    gps.delegate = self
    gps.activityType = .fitness
    gps.desiredAccuracy = kCLLocationAccuracyBest
    gps.distanceFilter = 5
    link.onChange = { [weak self] in self?.refresh() }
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
    let preferred = UserDefaults.standard.string(forKey: "language") ?? ""
    italian =
      (["it", "en"].contains(preferred)
        ? preferred : Bundle.preferredLocalizations(from: ["en", "it"]).first) == "it"
    if let journal, let waiting = try? journal.waiting(excluding: []) { pending = waiting.count }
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
    if let workout = try? await health.recoverActiveWorkoutSession(),
      workout.state == .running || workout.state == .paused
    {
      attach(workout)
      transition(running: workout.state == .running, date: Date())
    } else {
      // Do not count unobserved time after an unrecoverable interruption.
      transition(running: false, date: hike?.last?.time ?? hike?.started ?? Date())
      notice = text(
        "Interrupted. Finish to keep your GPS track.",
        "Interrotta. Termina per conservare la traccia GPS.")
    }
  }

  func start() async {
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
    position = nil
    healthResult = ""
    let workout = HKObjectType.workoutType()
    let route = HKSeriesType.workoutRoute()
    let reads: Set<HKObjectType> = [
      HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.stepCount),
      HKQuantityType(.oxygenSaturation), HKQuantityType(.distanceWalkingRunning),
    ]
    do {
      guard HKHealthStore.isHealthDataAvailable() else { throw TrailError.denied }
      try await health.requestAuthorization(toShare: [workout, route], read: reads)
      try RecordingAccess.check(
        workoutAllowed: health.authorizationStatus(for: workout) == .sharingAuthorized,
        peerActive: link.peerActive)
      let config = HKWorkoutConfiguration()
      config.activityType = .hiking
      config.locationType = .outdoor
      let live = try HKWorkoutSession(healthStore: health, configuration: config)
      attach(live)
      let state = Hike(start: Date())
      guard let builder else { throw TrailError.busy }
      try journal.write(state)
      hike = state
      link.recording(true)
      live.startActivity(with: state.started)
      try await builder.beginCollection(at: state.started)
      try await builder.addMetadata([HKMetadataKeyExternalUUID: state.id.uuidString])
      updateLocation()
    } catch TrailError.busy where session == nil {
      notice = text("Already recording on iPhone", "Registrazione attiva su iPhone")
    } catch {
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
      notice = text(
        "Cannot start. Check Health workout permissions and storage.",
        "Avvio impossibile. Controlla i permessi Allenamenti in Salute e lo spazio.")
    }
  }

  func toggle() {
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
    do { try journal?.write(state) } catch { storageError() }
    updateLocation()
  }

  private func storageError() {
    if !paused { session?.pause() }
    notice = text("Write failed. Check free space.", "Scrittura fallita. Controlla lo spazio.")
  }

  func finish() {
    guard !busy, paused, hike != nil else { return }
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
    if let live {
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
      _ = try journal.finish(state)
      if healthResult.isEmpty {
        healthResult = text("Health save unconfirmed", "Salvataggio Salute non confermato")
      }
      summary = state
      hike = nil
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
    if RecordingAccess.useGPS(recording: !paused, emergency: sos, authorized: allowed) {
      gps.allowsBackgroundLocationUpdates = !paused
      gps.startUpdatingLocation()
    } else {
      gps.stopUpdatingLocation()
      gps.allowsBackgroundLocationUpdates = false
      if (!paused || sos) && gps.authorizationStatus == .notDetermined {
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
