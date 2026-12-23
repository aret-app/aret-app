import CoreLocation
import SwiftUI
import WatchConnectivity
import WatchKit

// Launches for an active workout or an incoming receipt need the same recorder
// as a foreground launch. Keep the system task alive until WC drains its queue.
@MainActor
final class WatchLifecycle: NSObject, WKApplicationDelegate {
  lazy var recorder = Workout()
  private var transfers = Set<WKWatchConnectivityRefreshBackgroundTask>()
  private var observation: NSKeyValueObservation?

  func handleActiveWorkoutRecovery() { _ = recorder }

  func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
    _ = recorder
    for task in backgroundTasks {
      if let transfer = task as? WKWatchConnectivityRefreshBackgroundTask {
        transfers.insert(transfer)
      } else {
        task.setTaskCompletedWithSnapshot(false)
      }
    }
    guard !transfers.isEmpty else { return }
    observation = WCSession.default.observe(\.hasContentPending, options: [.initial, .new]) {
      [weak self] _, _ in
      Task { @MainActor in self?.completeIfIdle() }
    }
    Companion.shared.activated = { [weak self] in self?.completeIfIdle() }
    // Failed activation must not leave the task open indefinitely.
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
      self?.completeIfIdle(force: true)
    }
  }

  private func completeIfIdle(force: Bool = false) {
    guard
      force
        || (WCSession.default.activationState == .activated && !WCSession.default.hasContentPending)
    else { return }
    for task in transfers { task.setTaskCompletedWithSnapshot(false) }
    transfers.removeAll()
    observation = nil
    Companion.shared.activated = nil
  }
}

@main
struct AretWatchApp: App {
  @WKApplicationDelegateAdaptor(WatchLifecycle.self) private var lifecycle
  private var model: Workout { lifecycle.recorder }
  @Environment(\.scenePhase) private var phase
  var body: some Scene {
    WindowGroup {
      Dashboard(model: model)
        .onChange(of: phase) { _, value in
          if value == .active {
            Companion.shared.refresh()
            model.refresh()
          }
        }
    }
  }
}

private let accent = Color(red: 1, green: 152 / 255, blue: 91 / 255)
private let surface = Color(red: 0.13, green: 0.135, blue: 0.15)
private let alertRed = Color(red: 1, green: 0.51, blue: 0.53)
private let danger = Color(red: 0.65, green: 0.17, blue: 0.21)

private struct Tile: ButtonStyle {
  var background = surface
  var ink = Color.white
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.headline).multilineTextAlignment(.center)
      .foregroundStyle(ink).padding(.horizontal, 5).padding(.vertical, 3)
      .frame(maxWidth: .infinity, minHeight: 44)
      .background(background, in: RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).stroke(ink.opacity(ink == alertRed ? 0.6 : 0.13)))
      .opacity(configuration.isPressed ? 0.65 : 1)
  }
}

private struct Dashboard: View {
  @ObservedObject var model: Workout
  private final class Presentation: ObservableObject {
    @Published var emergency = false
    @Published var confirm = false
  }
  @StateObject private var sheet = Presentation()
  @Environment(\.isLuminanceReduced) private var dimmed
  @Environment(\.dynamicTypeSize) private var type
  private func t(_ en: String, _ it: String) -> String { model.text(en, it) }
  var body: some View {
    NavigationStack {
      VStack(spacing: 4) {
        ScrollView {
          VStack(spacing: 6) {
            if let message = model.notice { Text(message).font(.footnote).foregroundStyle(.yellow) }
            if model.busy { ProgressView().accessibilityLabel(t("Please wait", "Attendi")) }
            if let state = model.hike {
              if model.paused && !model.recoveredOnly {
                Text(t("Paused", "In pausa")).font(.headline).foregroundStyle(accent)
                Button(t("Finish", "Termina")) { sheet.confirm = true }
                  .buttonStyle(Tile(background: accent, ink: .black)).disabled(model.busy)
              }
              TimelineView(.periodic(from: .now, by: model.paused || dimmed ? 60 : 1)) { clock in
                metrics(state, now: clock.date, live: true)
              }
            } else if let state = model.summary {
              Image(systemName: "checkmark.circle").font(.title2).foregroundStyle(accent)
              Text(
                state.count > 0
                  ? t("Saved locally", "Salvata in locale")
                  : t("No GPS track", "Nessuna traccia GPS")
              ).font(.headline)
              if state.count > 0 {
                Text(
                  model.awaitingPhone
                    ? t("Waiting for iPhone", "In attesa di iPhone")
                    : t("Synced to iPhone", "Sincronizzata con iPhone")
                ).font(.footnote)
              }
              if !model.healthResult.isEmpty { Text(model.healthResult).font(.footnote) }
              metrics(state, now: Date(), live: false)
              if let kcal = model.energy { Text("\(Int(kcal)) kcal") }
              if let steps = model.steps { Text("\(Int(steps)) " + t("steps", "passi")) }
              if let (value, date) = model.oxygen {
                Text(
                  "SpO₂ \(Int(value.rounded()))% · \(date.formatted(date:.omitted,time:.shortened))"
                ).font(.footnote)
              }
            } else {
              home
            }
          }.padding(.horizontal, 3)
        }
        HStack(spacing: 5) {
          if model.hike != nil {
            if model.recoveredOnly {
              Button(t("Finish", "Termina")) { sheet.confirm = true }.buttonStyle(Tile()).disabled(
                model.busy)
            } else {
              Button {
                model.toggle()
              } label: {
                HStack(spacing: 3) {
                  Image(systemName: model.paused ? "play.fill" : "pause.fill").font(.caption2)
                  Text(model.paused ? t("Resume", "Riprendi") : t("Pause", "Pausa")).font(
                    .footnote.bold()
                  ).minimumScaleFactor(0.8)
                }
              }.buttonStyle(Tile()).disabled(model.busy)
            }
          } else if model.summary != nil {
            Button(t("Done", "Fine")) { model.summary = nil }.buttonStyle(Tile())
          } else {
            if model.busy || model.notice != nil {
              Text("ARET").frame(maxWidth: .infinity)
            } else {
              Label(
                model.pending > 0
                  ? "\(model.pending) " + t("pending", "in attesa") : "Offline",
                systemImage: model.pending > 0 ? "clock" : "arrow.down.to.line"
              )
              .font(.caption2.bold()).foregroundStyle(model.pending > 0 ? Color.yellow : Color.mint)
              .frame(maxWidth: .infinity)
              .accessibilityHint(
                t("Local recording without a phone", "Registrazione locale senza telefono"))
            }
          }
          Button {
            sheet.emergency = true
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "phone")
              Text("SOS")
            }
          }.buttonStyle(Tile(background: danger.opacity(0.33), ink: alertRed))
        }
      }
      .background(Color.black.ignoresSafeArea())
      .navigationTitle(model.hike == nil ? "ARET" : t("• ACTIVITY", "• ATTIVITÀ"))
      .toolbarColorScheme(.dark, for: .navigationBar)
      .alert(t("End hike?", "Termina escursione?"), isPresented: $sheet.confirm) {
        Button(t("Finish", "Termina")) { model.finish() }
        Button(t("Cancel", "Annulla"), role: .cancel) {}
      } message: {
        if model.hike?.count == 0 {
          Text(t("No GPS track will be saved.", "Non verrà salvata una traccia GPS."))
        }
      }
      .sheet(isPresented: $sheet.emergency) { Emergency(model: model) }
    }.tint(accent).environment(\.locale, Locale(identifier: model.italian ? "it" : "en"))
  }

  private var home: some View {
    VStack(spacing: 6) {
      HStack {
        Image(systemName: "mountain.2").foregroundStyle(accent)
        Text("ARET").bold()
        Spacer()
      }.font(.title2).accessibilityElement(children: .combine)
      Button {
        Task { await model.start() }
      } label: {
        HStack(spacing: 3) {
          Image(systemName: "play")
          VStack(spacing: 1) {
            Text(t("Record", "Registra"))
            Text(t("Without a route", "Senza itinerario")).font(.caption2)
          }
          .frame(maxWidth: .infinity)
        }
      }.buttonStyle(Tile(background: accent, ink: .black)).disabled(model.busy)
      HStack {
        Image(systemName: "map").foregroundStyle(accent)
        VStack(spacing: 1) {
          Text(t("Routes", "Percorsi")).font(.headline)
          Text(t("Not available", "Non disponibili")).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
      }.padding(.horizontal, 8).frame(minHeight: 44).background(
        surface, in: RoundedRectangle(cornerRadius: 18)
      )
      .accessibilityElement(children: .combine)
    }
  }

  private func metrics(_ state: Hike, now: Date, live: Bool) -> some View {
    let seconds = Int(state.seconds(at: now))
    let point = state.last
    let fresh =
      !live
      || (point.map {
        now.timeIntervalSince($0.time) < 45 && $0.time >= (state.runningSince ?? .distantPast)
      } ?? false)
    let bpm = model.heart.flatMap { value, date in
      live && !model.paused && now.timeIntervalSince(date) < 30 ? Int(value.rounded()) : nil
    }
    return VStack(spacing: 2) {
      Text(String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60))
        .font(.system(.title, design: .default, weight: .bold)).monospacedDigit().lineLimit(1)
        .minimumScaleFactor(0.6)
      Text(t("ACTIVE TIME", "TEMPO ATTIVO")).font(.caption2.bold()).foregroundStyle(.secondary)
      Divider()
      LazyVGrid(
        columns: Array(
          repeating: GridItem(.flexible(), alignment: .leading),
          count: type.isAccessibilitySize ? 1 : 2), spacing: 5
      ) {
        metric(
          t("Distance", "Distanza"),
          state.count > 1
            ? (state.metres / 1000).formatted(.number.precision(.fractionLength(1))) + " km" : "—")
        metric(
          t("Ascent", "Dislivello"),
          state.hasElevationPair
            ? "+\(Int(state.ascent.rounded())) m" : "—", accent)
        metric(
          live ? t("Altitude", "Quota") : t("Last altitude", "Ultima quota"),
          fresh ? point?.elevation.map { "\(Int($0.rounded())) m" } ?? "—" : "—")
        if live { metric(t("Heart rate", "Battito"), bpm.map { "\($0) bpm" } ?? "—", alertRed) }
      }
      if live && !model.paused && (!fresh || model.deniedGPS) {
        Text(
          model.deniedGPS
            ? t("Location denied", "Posizione negata") : t("Waiting for GPS", "In attesa del GPS")
        ).font(.caption2).foregroundStyle(.yellow)
      }
    }
  }
  private func metric(_ label: String, _ value: String, _ color: Color = .white) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(value).font(.headline.bold()).lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(
        color)
      Text(label).font(.caption2).foregroundStyle(.secondary)
    }.accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityValue(value)
  }
}

private struct Emergency: View {
  @ObservedObject var model: Workout
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  private final class Presentation: ObservableObject {
    @Published var confirming = false
    @Published var unavailable = false
  }
  @StateObject private var sheet = Presentation()
  private func t(_ en: String, _ it: String) -> String { model.text(en, it) }
  var body: some View {
    ScrollView {
      VStack(spacing: 5) {
        Label("SOS", systemImage: "phone").font(.title2.bold()).foregroundStyle(alertRed)
        Text(t("Request help", "Richiedi soccorso")).font(.footnote.bold())
        TimelineView(.periodic(from: .now, by: 5)) { tick in
          VStack {
            if let point = model.position, !model.deniedGPS,
              tick.date.timeIntervalSince(point.timestamp) < 60
            {
              let lat = point.coordinate.latitude
              let lon = point.coordinate.longitude
              Text(
                String(
                  format: "%.5f %@ %.5f %@", abs(lat), lat < 0 ? "S" : "N", abs(lon),
                  lon < 0 ? "W" : "E")
              ).bold()
              Text(
                "±\(Int(point.horizontalAccuracy.rounded(.up))) m · \(max(0,Int(tick.date.timeIntervalSince(point.timestamp)))) s"
              ).font(.caption2)
            } else {
              Text(t("GPS unavailable", "GPS non disponibile"))
            }
          }.font(.footnote).padding(6).frame(maxWidth: .infinity).background(
            surface, in: RoundedRectangle(cornerRadius: 12))
        }
        Button {
          sheet.confirming = true
        } label: {
          Label(t("Call 112", "Chiama 112"), systemImage: "phone")
        }
        .buttonStyle(Tile(background: danger))
        if sheet.unavailable {
          Text(t("Cannot open Phone", "Telefono non disponibile")).foregroundStyle(.yellow)
        }
        Text(
          t(
            "Apple SOS: hold the side button. Connection required. Coordinates aren’t sent by ARET.",
            "Per SOS Apple tieni premuto il tasto laterale. Serve una connessione. ARET non invia le coordinate."
          )
        ).font(.caption2)
        Button(t("Cancel", "Annulla")) { dismiss() }.buttonStyle(Tile())
      }
    }
    .onAppear { model.emergency(true) }
    .onDisappear { model.emergency(false) }
    .alert(t("Call 112?", "Chiamare il 112?"), isPresented: $sheet.confirming) {
      Button(t("Confirm call", "Conferma chiamata"), role: .destructive) {
        #if targetEnvironment(simulator) || DEBUG
          sheet.unavailable = true
        #else
          if let url = URL(string: "tel:112") { openURL(url) }
        #endif
      }
      Button(t("Cancel", "Annulla"), role: .cancel) {}
    } message: {
      Text(
        t(
          "Only in an emergency where 112 is supported.",
          "Solo in caso di emergenza dove è attivo il 112."))
    }
  }
}
