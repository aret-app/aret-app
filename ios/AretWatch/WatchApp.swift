import CoreLocation
import HealthKit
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

  func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
    // A launch request is not permission to start a second recorder.
    _ = recorder
    Companion.shared.refresh()
  }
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
    configuration.label.font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.72)
      .multilineTextAlignment(.center)
      .foregroundStyle(ink).padding(.horizontal, 5).padding(.vertical, 3)
      .frame(maxWidth: .infinity, minHeight: 36)
      .background(background, in: RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).stroke(ink.opacity(ink == alertRed ? 0.6 : 0.13)))
      .opacity(configuration.isPressed ? 0.65 : 1)
  }
}

private struct Dashboard: View {
  @ObservedObject var model: Workout
  @StateObject private var atlas = Atlas()
  private final class Presentation: ObservableObject {
    @Published var assign = false
    @Published var emergency = false
    @Published var confirm = false
    @Published var pan: Geo?
  }
  @StateObject private var sheet = Presentation()
  @Environment(\.isLuminanceReduced) private var dimmed
  @Environment(\.scenePhase) private var phase
  private func t(_ en: String, _ it: String) -> String { model.text(en, it) }
  @ScaledMetric(relativeTo: .caption2) private var small: CGFloat = 10
  @ScaledMetric(relativeTo: .footnote) private var normal: CGFloat = 13
  private var active: Bool { model.current != nil }
  private var position: Geo? {
    if let peer = model.peer {
      return peer.hike.last.flatMap {
        abs($0.time.timeIntervalSinceNow) < 60 ? Geo($0.lon, $0.lat) : nil
      }
    }
    guard !model.deniedGPS, let loc = model.position, abs(loc.timestamp.timeIntervalSinceNow) < 60
    else { return nil }
    return Geo(loc.coordinate.longitude, loc.coordinate.latitude)
  }
  private func locate() {
    if let position {
      atlas.locate(
        position, accuracy: model.peer == nil ? model.position?.horizontalAccuracy ?? -1 : 50)
    }
  }
  private func duration(_ state: Hike, _ date: Date) -> String {
    let seconds = Int(state.seconds(at: model.connected ? date : model.peer?.sent ?? date))
    return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
  }
  private var heading: String {
    if atlas.search { return t("Routes", "Percorsi") }
    if atlas.editing { return t("Plan", "Crea percorso") }
    if atlas.data { return t("Activity", "Attività") }
    if atlas.credits { return t("Sources", "Fonti") }
    if !active && atlas.selection != nil { return t("Route", "Percorso") }
    return "ARET"
  }
  var body: some View {
    GeometryReader { space in
      let width = space.size.width
      let height = space.size.height
      VStack(spacing: 2) {
        HStack {
          if let state = model.current, !atlas.data {
            TimelineView(.periodic(from: .now, by: model.paused || dimmed ? 60 : 1)) { tick in
              Text((model.peer == nil ? "● " : "⌚︎ ") + duration(state, tick.date)).monospacedDigit()
                .foregroundStyle(accent)
            }
          } else if atlas.data {
            Button("‹ " + heading) { atlas.data = false }.buttonStyle(.plain).accessibilityLabel(
              t("Back to map", "Torna alla mappa"))
          } else {
            Text(heading)
          }
          Spacer(minLength: 0)
        }.font(.system(size: normal, weight: .bold)).lineLimit(1).minimumScaleFactor(0.65)
          .padding(.leading, width * 0.095).padding(.trailing, width * 0.36)
          .frame(height: height * 0.148, alignment: .bottomLeading).padding(.bottom, 1)
        Group {
          if let summary = model.summary {
            result(summary)
          } else if atlas.credits {
            sources
          } else if atlas.search {
            search
          } else if atlas.details, let trail = atlas.selection {
            detail(trail)
          } else if atlas.data, let state = model.current {
            ScrollView {
              TimelineView(.periodic(from: .now, by: model.paused || dimmed ? 60 : 1)) { tick in
                metrics(state, now: tick.date, live: true).padding(.horizontal, 7).padding(
                  .top, max(0, (height - 200) * 0.22))
              }
            }.simultaneousGesture(
              DragGesture(minimumDistance: 18).onEnded { v in
                if v.translation.width > abs(v.translation.height) { atlas.data = false }
              })
          } else {
            map
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        footer.padding(.horizontal, width * 0.035)
      }.padding(.bottom, height * 0.052).frame(width: width, height: height)
    }.ignoresSafeArea(.container, edges: .vertical)
      .background(Color.black.ignoresSafeArea()).tint(accent)
      .environment(\.locale, Locale(identifier: model.italian ? "it" : "en"))
      .onAppear {
        model.visible(phase == .active)
        if active { atlas.session(model.current) }
        locate()
        atlas.refresh(force: true)
      }
      .onChange(of: phase) { _, value in
        model.visible(value == .active)
        if value == .active {
          locate()
          atlas.refresh(force: true)
        }
      }
      .onChange(of: model.current?.id) { _, _ in
        atlas.session(model.current)
        locate()
      }
      .onChange(of: model.connected) { _, connected in if connected { atlas.refresh(force: true) } }
      .onChange(of: model.position?.timestamp) { _, _ in locate() }
      .onChange(of: model.peer?.revision) { _, _ in locate() }
      .onChange(of: Companion.shared.scope) { _, _ in
        atlas.account()
        atlas.refresh(force: true)
      }
      .onReceive(model.$incoming) { trail in
        guard let trail, model.current == nil || model.current?.trailID == trail.id else { return }
        atlas.account()
        atlas.pick(trail, send: false)
        if active {
          atlas.session(model.current)
          locate()
        }
      }
      .alert(
        t(
          "Send unassigned hikes to the current iPhone account?",
          "Inviare le escursioni senza account all’account iPhone attuale?"),
        isPresented: $sheet.assign
      ) {
        Button(t("Send", "Invia")) { model.assignPending() }
        Button(t("Cancel", "Annulla"), role: .cancel) {}
      }
      .sheet(isPresented: $sheet.emergency) { Emergency(model: model) }
      .alert(t("End hike?", "Termina escursione?"), isPresented: $sheet.confirm) {
        Button(t("Finish", "Termina")) { model.finish() }
        Button(t("Cancel", "Annulla"), role: .cancel) {}
      } message: {
        if model.current?.count == 0 {
          Text(t("No GPS track will be saved.", "Non verrà salvata una traccia GPS."))
        }
      }
      .alert(
        "ARET",
        isPresented: Binding(
          get: { model.notice != nil || atlas.message != nil },
          set: {
            if !$0 {
              model.notice = nil
              atlas.message = nil
            }
          })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(model.notice ?? atlas.message ?? "")
      }
  }
  private var footer: some View {
    HStack(spacing: 4) {
      if model.summary != nil {
        Button(t("Done", "Fine")) {
          model.summary = nil
          model.visible(true)
        }.buttonStyle(Tile())
      } else if atlas.credits || atlas.details {
        Button(t("Map", "Mappa")) {
          atlas.credits = false
          atlas.details = false
        }.buttonStyle(Tile())
      } else if active {
        if model.paused || model.recoveredOnly {
          Button {
            sheet.confirm = true
          } label: {
            Image(systemName: "stop.fill")
          }.buttonStyle(Tile()).frame(width: 44).accessibilityLabel(t("Finish", "Termina"))
        }
        if !model.recoveredOnly {
          Button(model.paused ? t("Resume", "Riprendi") : t("Pause", "Pausa")) { model.toggle() }
            .buttonStyle(Tile()).disabled(model.busy)
        }
      } else if atlas.search {
        Button {
          edit([])
        } label: {
          Label(t("Plan", "Crea"), systemImage: "plus")
        }.buttonStyle(Tile()).accessibilityLabel(t("Create route", "Crea percorso"))
      } else if atlas.editing {
        Button(t("Calculate", "Calcola")) { atlas.lookup("plan", italian: model.italian) }
          .buttonStyle(Tile(background: accent, ink: .black)).disabled(
            atlas.points.count < 2 || atlas.busy)
      } else {
        Button {
          Task { await model.start(trail: atlas.selection) }
        } label: {
          HStack {
            Image(systemName: "play")
            Text(atlas.selection == nil ? t("Record", "Registra") : t("Start", "Inizia"))
          }
        }.buttonStyle(Tile(background: accent, ink: .black)).disabled(model.busy)
      }
      Button("SOS") { sheet.emergency = true }.buttonStyle(
        Tile(background: danger.opacity(0.35), ink: alertRed)
      ).frame(width: 52)
    }.padding(.horizontal, 4)
  }
  private func edit(_ points: [Geo]) {
    atlas.selection = nil
    atlas.search = false
    atlas.editing = true
    atlas.points = points
    atlas.details = false
    atlas.following = false
  }
  private func chip(_ value: String) -> some View {
    Text(value).font(.system(size: small, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
      .padding(.horizontal, 5)
      .padding(.vertical, 3).background(Color.black.opacity(0.83), in: Capsule())
  }
  private func control(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View
  {
    Button(action: action) {
      Image(systemName: icon).font(.footnote.bold()).frame(width: 27, height: 27).background(
        .black.opacity(0.82), in: Circle()
      ).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(label)
  }
  private func weather(_ state: Hike) -> String? {
    guard let id = state.trailID, id == model.warning["id"] as? String,
      let time = model.warning["issued"] as? Double, let eta = model.warning["arrival"] as? Double,
      (0...1800).contains(Date().timeIntervalSince1970 - time), eta > Date().timeIntervalSince1970
    else { return nil }
    let label =
      model.warning["storm"] as? Bool == true
      ? t("Storm risk", "Rischio temporali") : t("Rain likely", "Pioggia probabile")
    return label + " "
      + Date(timeIntervalSince1970: eta).formatted(date: .omitted, time: .shortened)
  }
  private var map: some View {
    GeometryReader { geo in
      ZStack {
        canvas
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 6).onChanged { value in
              if active && atlas.following { return }
              if sheet.pan == nil { sheet.pan = atlas.center }
              if let p = sheet.pan {
                atlas.following = false
                atlas.center = Geo.project(
                  p.x - value.translation.width / atlas.pixels,
                  p.y - value.translation.height / atlas.pixels)
                atlas.refresh()
              }
            }.onEnded { value in
              if active && atlas.following && value.translation.width < -20
                && abs(value.translation.width) > abs(value.translation.height)
              {
                atlas.data = true
              }
              sheet.pan = nil
            }
          )
          .onTapGesture { location in
            if active {
              atlas.following = false
              return
            }
            let p = Geo.project(
              atlas.center.x + (location.x - geo.size.width / 2) / atlas.pixels,
              atlas.center.y + (location.y - anchorY(geo.size.height)) / atlas.pixels)
            if atlas.editing {
              if atlas.points.count < 8 { atlas.points.append(p) }
            } else {
              atlas.search = true
              atlas.lookup("near", at: p, italian: model.italian)
            }
          }
          .focusable().digitalCrownRotation(
            $atlas.zoom, from: 9, through: 16, by: 0.25, sensitivity: .low, isContinuous: false,
            isHapticFeedbackEnabled: true
          )
          .onChange(of: atlas.zoom) { _, _ in atlas.refresh() }
          .accessibilityLabel(t("ARET map. Crown to zoom.", "Mappa ARET. Corona per zoom."))
        VStack(spacing: 0) {
          HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
              if let state = model.current {
                if model.peer != nil && !model.connected {
                  chip(t("Last iPhone update", "Ultimo dato iPhone")).foregroundStyle(.yellow)
                } else if atlas.guide?.off == true {
                  chip(t("Off route", "Fuori percorso")).foregroundStyle(alertRed)
                } else if model.paused {
                  chip(t("Paused", "In pausa"))
                } else if let warning = weather(state) {
                  chip(warning).foregroundStyle(.yellow)
                } else if position != nil, let metres = atlas.guide?.remaining {
                  chip(
                    "↗ \(Int(metres)) m" + (atlas.guide?.climbing.map { " ↑ \(Int($0)) m" } ?? ""))
                } else {
                  chip(state.trailTitle ?? t("Free recording", "Registrazione libera"))
                }
              } else if atlas.editing {
                chip("\(atlas.points.count)/8 · " + t("Tap map", "Tocca la mappa"))
              } else if atlas.selection == nil {
                chip(
                  position == nil
                    ? (model.deniedGPS
                      ? t("GPS denied", "GPS negato") : t("Waiting for GPS", "Attesa GPS"))
                    : "↑ N · GPS")
              }
              if !atlas.coverage {
                Text(t("Map unavailable", "Mappa assente")).font(
                  .system(size: small, weight: .semibold)
                ).lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(.yellow).padding(
                  .horizontal, 4)
              }
            }.allowsHitTesting(false)
            Spacer(minLength: 0)
          }.padding(.trailing, 36)
          Spacer(minLength: 0)
          if !active && !atlas.editing, let trail = atlas.selection {
            Button {
              atlas.details = true
            } label: {
              row(trail, compact: true)
            }.buttonStyle(.plain).padding(.trailing, 36)
          } else if let state = model.current, state.count > 1, atlas.guide == nil {
            chip(
              String(format: "%.1f km", state.metres / 1000)
                + (state.hasElevationPair ? " ↑ \(Int(state.ascent)) m" : "")
            ).allowsHitTesting(false)
          }
          HStack(spacing: 2) {
            Button {
              atlas.credits = true
            } label: {
              Text("© OpenMapTiles\n© OpenStreetMap ⓘ").font(.system(size: small * 0.85))
                .minimumScaleFactor(0.7)
                .lineLimit(2).multilineTextAlignment(.leading).fixedSize(
                  horizontal: false, vertical: true)
            }.buttonStyle(.plain).accessibilityLabel(
              t("Map sources and downloads", "Fonti e download"))
            Spacer(minLength: 0)
            Text("↑N \(Int(32*atlas.center.circumference/atlas.pixels)) m").font(
              .system(size: small)
            )
            .minimumScaleFactor(0.6).lineLimit(1).overlay(alignment: .top) {
              Rectangle().frame(width: 32, height: 1)
            }
          }.padding(2).background(.black.opacity(0.8))
        }.padding(2)
        HStack {
          Spacer()
          VStack(spacing: 0) {
            if active {
              control("chart.bar", t("Data", "Dati")) { atlas.data = true }
            } else if atlas.editing || atlas.selection != nil {
              control("xmark", t("Cancel", "Annulla")) {
                edit([])
                atlas.editing = false
              }
              if atlas.editing {
                control("arrow.uturn.backward", t("Undo", "Annulla punto")) {
                  if !atlas.points.isEmpty { atlas.points.removeLast() }
                }
              }
            } else {
              control("magnifyingglass", t("Search", "Cerca")) {
                atlas.search = true
                atlas.lookup("near", italian: model.italian)
              }
              control("point.topleft.down.to.point.bottomright.curvepath", t("Plan", "Pianifica")) {
                edit([])
              }
            }
            control("location", t("Recenter", "Ricentra")) {
              atlas.following = true
              locate()
              atlas.refresh(force: true)
            }
          }.frame(width: 38).padding(.bottom, 25)
        }
        if atlas.busy || model.busy { ProgressView().allowsHitTesting(false) }
      }.clipShape(RoundedRectangle(cornerRadius: 12))
    }
  }
  private func anchorY(_ height: CGFloat) -> CGFloat {
    // Reserve room for the preview. Use the same origin for taps and tiles.
    height * (atlas.selection != nil && !active ? 0.34 : 0.48)
  }
  private var canvas: some View {
    Canvas { ctx, size in
      let scale = atlas.pixels
      let center = atlas.center
      func xy(_ p: Geo) -> CGPoint {
        CGPoint(
          x: size.width / 2 + CGFloat((p.x - center.x) * scale),
          y: anchorY(size.height) + CGFloat((p.y - center.y) * scale))
      }
      ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(surface))
      for (key, image) in atlas.images {
        let n = Double(1 << key.z)
        let side = CGFloat(scale / n)
        ctx.draw(
          Image(uiImage: image),
          in: CGRect(
            origin: xy(Geo.project(Double(key.x) / n, Double(key.y) / n)),
            size: CGSize(width: side + 0.4, height: side + 0.4)))
      }
      func stroke(_ line: [Geo], _ color: Color) {
        guard let a = line.first else { return }
        var path = Path()
        path.move(to: xy(a))
        for p in line.dropFirst() { path.addLine(to: xy(p)) }
        ctx.stroke(path, with: .color(.black.opacity(0.7)), lineWidth: 5)
        ctx.stroke(path, with: .color(color), lineWidth: 3)
      }
      for line in atlas.selection?.paths ?? [] { stroke(line, accent) }
      if active { stroke(model.trace, atlas.selection == nil ? accent : .white) }
      for (i, p) in atlas.points.enumerated() where atlas.editing {
        let a = xy(p)
        ctx.fill(
          Path(ellipseIn: CGRect(x: a.x - 8, y: a.y - 8, width: 16, height: 16)),
          with: .color(accent))
        ctx.draw(Text("\(i+1)").font(.caption2.bold()).foregroundColor(.black), at: a)
      }
      if let p = position {
        let a = xy(p)
        let circle = Path(ellipseIn: CGRect(x: a.x - 8, y: a.y - 8, width: 16, height: 16))
        ctx.fill(circle, with: .color(.cyan))
        ctx.stroke(circle, with: .color(.white), lineWidth: 2)
        let course: Double? = {
          if model.peer == nil, let course = model.position?.course, course >= 0 { return course }
          guard let previous = model.trace.dropLast().last, previous.distance(p) > 4 else {
            return nil
          }
          return atan2(p.x - previous.x, previous.y - p.y) * 180 / .pi
        }()
        if let course {
          ctx.translateBy(x: a.x, y: a.y)
          ctx.rotate(by: .degrees(course - 45))
          ctx.draw(Image(systemName: "location.fill"), at: .zero)
        }
      }
    }
  }
  private func row(_ trail: Trail, compact: Bool = false) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      let suffix = trail.area.map { " from " + $0 } ?? ""
      let name =
        !suffix.isEmpty && trail.title.hasSuffix(suffix)
        ? String(trail.title.dropLast(suffix.count)) : trail.title
      Text(name).font(.system(size: normal, weight: .bold)).lineLimit(compact ? 1 : nil)
        .minimumScaleFactor(0.75)
      if !compact, let area = trail.area, !area.isEmpty {
        Text(area).font(.caption2).foregroundStyle(.secondary)
      }
      let info = [
        trail.length.map { String(format: "%.1f km", $0 / 1000) },
        trail.ascent.map { "↑\(Int($0)) m" }, trail.grade == "unknown" ? nil : trail.grade,
        trail.minutes.map { "\($0/60)h \($0%60)" },
      ].compactMap { $0 }.joined(separator: " · ")
      if !info.isEmpty {
        Text(info).font(.system(size: small)).lineLimit(compact ? 1 : 2).minimumScaleFactor(0.7)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).padding(5).background(
      surface, in: RoundedRectangle(cornerRadius: 10))
  }
  private var search: some View {
    ScrollView {
      HStack {
        TextField(t("Destination", "Cerca meta"), text: $atlas.input).onSubmit {
          atlas.lookup("places", italian: model.italian)
        }
        Button {
          atlas.search = false
        } label: {
          Image(systemName: "xmark")
        }.frame(width: 36).accessibilityLabel(t("Close", "Chiudi"))
      }
      Button(atlas.input.isEmpty ? t("NEARBY", "VICINO A TE") : t("Search", "Cerca")) {
        atlas.lookup(atlas.input.isEmpty ? "near" : "places", italian: model.italian)
      }
      .buttonStyle(.plain).font(.system(size: small, weight: .bold)).foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
      if atlas.busy { ProgressView() }
      ForEach(atlas.rows) { r in
        Button {
          let parts = r.id.split(separator: ":", maxSplits: 1)
          if parts.count == 2 {
            atlas.lookup(
              parts[0] == "place" ? "tours" : String(parts[0]), id: String(parts[1]),
              italian: model.italian)
          }
        } label: {
          row(r, compact: r.length != nil)
        }.buttonStyle(.plain).disabled(r.complete == false)
      }
      if !atlas.saved.isEmpty { Text(t("On Watch", "Sul Watch")).font(.caption2) }
      ForEach(atlas.saved) { r in
        Button {
          atlas.pick(r, send: true)
        } label: {
          row(r, compact: r.length != nil)
        }.buttonStyle(.plain)
      }
    }
  }
  private func detail(_ trail: Trail) -> some View {
    ScrollView {
      row(trail)
      if !atlas.points.isEmpty { Button(t("Edit points", "Modifica punti")) { edit(atlas.points) } }
      downloads
    }
  }
  private var downloads: some View {
    VStack {
      Button(t("Cache area", "Scarica zona")) { atlas.download() }.disabled(atlas.downloads > 0)
      Text(t("Up to 48 tiles · automatic eviction", "Fino a 48 riquadri · ricambio automatico"))
        .font(.caption2)
      Text("\(atlas.downloads) ↓ · \(atlas.failures) " + t("failed", "falliti")).font(.caption2)
      if model.pending > 0 {
        Text("\(model.pending) " + t("waiting for iPhone", "in attesa di iPhone"))
        if !model.unassigned.isEmpty {
          Button(t("Link hikes", "Associa uscite")) { sheet.assign = true }
        }
      }
      Button(t("Clear cache", "Svuota cache")) { atlas.clear() }
    }
  }
  private var sources: some View {
    ScrollView {
      if let state = model.current, let warning = weather(state),
        let source = model.warning["source"] as? String
      {
        Text(warning)
        Text(source)
      }
      Text(t("Map sources", "Fonti mappa")).bold()
      Link(
        "© OpenStreetMap contributors · ODbL",
        destination: URL(string: "https://www.openstreetmap.org/copyright")!)
      Link("© OpenMapTiles · CC BY 4.0", destination: URL(string: "https://openmaptiles.org/")!)
      Link(
        "TINITALY / INGV · CC BY 4.0",
        destination: URL(string: "https://doi.org/10.13127/tinitaly/1.1")!)
      Link("MapLibre Native · BSD", destination: URL(string: "https://maplibre.org/")!)
      downloads
    }.font(.footnote)
  }
  private func result(_ state: Hike) -> some View {
    ScrollView {
      Text(
        state.count > 0
          ? t("Saved locally", "Salvata in locale") : t("No GPS track", "Nessuna traccia GPS")
      ).bold().foregroundStyle(accent)
      if state.count > 0 {
        Text(
          model.awaitingPhone
            ? t("Waiting for iPhone", "In attesa di iPhone")
            : t("Received on iPhone", "Ricevuta su iPhone"))
      }
      Text(model.healthResult).font(.caption2)
      metrics(state, now: Date(), live: false)
      if let kcal = model.energy { Text("\(Int(kcal)) kcal") }
      if let steps = model.steps { Text("\(Int(steps)) " + t("steps", "passi")) }
      if let (value, date) = model.oxygen {
        Text("SpO₂ \(Int(value.rounded()))% · \(date.formatted(date:.omitted,time:.shortened))")
      }
    }
  }
  @Environment(\.dynamicTypeSize) private var type
  private func metrics(_ state: Hike, now: Date, live: Bool) -> some View {
    let seconds = Int(state.seconds(at: model.connected ? now : model.peer?.sent ?? now))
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
        .font(.system(size: normal * 1.72, weight: .bold)).monospacedDigit().lineLimit(1)
        .minimumScaleFactor(0.6)
      Text(t("ACTIVE TIME", "TEMPO ATTIVO")).font(.system(size: small * 0.83, weight: .bold))
        .foregroundStyle(.secondary)
      Divider()
      LazyVGrid(
        columns: Array(
          repeating: GridItem(.flexible(), alignment: .leading),
          count: type.isAccessibilitySize ? 1 : 2), spacing: 3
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
      if live && model.peer == nil && !model.paused && (!fresh || model.deniedGPS) {
        Text(
          model.deniedGPS
            ? t("Location denied", "Posizione negata") : t("Waiting for GPS", "In attesa del GPS")
        ).font(.caption2).foregroundStyle(.yellow)
      }
    }
  }
  private func metric(_ label: String, _ value: String, _ color: Color = .white) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(value).font(.system(size: normal * 1.12, weight: .bold)).lineLimit(1).minimumScaleFactor(
        0.65
      ).foregroundStyle(
        color)
      Text(label).font(.system(size: small)).foregroundStyle(.secondary)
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
      VStack(spacing: 2) {
        Label("SOS", systemImage: "phone").font(.headline.bold()).foregroundStyle(alertRed)
          .accessibilityLabel(t("Request help", "Richiedi soccorso"))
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
          }.font(.caption2).padding(3).frame(maxWidth: .infinity).background(
            surface, in: RoundedRectangle(cornerRadius: 12))
        }
        Button {
          sheet.confirming = true
        } label: {
          Label(t("Call 112", "Chiama 112"), systemImage: "phone")
        }
        .buttonStyle(Tile(background: danger))
        Button(t("Cancel", "Annulla")) { dismiss() }.buttonStyle(.plain).font(.footnote.bold())
          .frame(minHeight: 32)
        if sheet.unavailable {
          Text(t("Cannot open Phone", "Telefono non disponibile")).foregroundStyle(.yellow)
        }
        Text(
          t(
            "Apple SOS: hold the side button. Connection required. Coordinates aren’t sent by ARET.",
            "Per SOS Apple tieni premuto il tasto laterale. Serve una connessione. ARET non invia le coordinate."
          )
        ).font(.caption2)

      }
    }
    .background(Color.black.ignoresSafeArea())
    .onAppear { model.emergency(true) }
    .onDisappear { model.emergency(false) }
    .alert(t("Call 112?", "Chiamare il 112?"), isPresented: $sheet.confirming) {
      Button(t("Confirm call", "Conferma chiamata"), role: .destructive) {
        #if targetEnvironment(simulator) || DEBUG || PROFILE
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
