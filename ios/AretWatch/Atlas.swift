import SwiftUI
import WatchKit

struct Square: Hashable {
  let z, x, y: Int
  var key: String { "\(z)-\(x)-\(y).jpg" }
  init(_ z: Int, _ x: Int, _ y: Int) {
    self.z = z
    self.x = x
    self.y = y
  }
  init(_ point: Geo, _ zoom: Int) {
    let n = Double(1 << zoom)
    self.init(zoom, Int(point.x * n), Int(point.y * n))
  }
  var neighborhood: [Square] {
    [self]
      + [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)].map {
        Square(z, x + $0.0, y + $0.1)
      }
  }
}

@MainActor final class Atlas: ObservableObject {
  @Published var center = Geo(12.5, 42)
  @Published var zoom = 14.0
  @Published var following = true
  @Published var images = [Square: UIImage]()
  @Published var busy = false
  @Published var saved = [Trail]()
  @Published var selection: Trail?
  @Published var search = false
  @Published var input = ""
  @Published var rows = [Trail]()
  @Published var editing = false
  @Published var points = [Geo]()
  @Published var guide: Guide?
  @Published var details = false
  @Published var data = false
  @Published var credits = false
  @Published var downloads = 0
  @Published var failures = 0
  @Published var message: String?
  private var generation = 0
  private var queue = [Square]()
  private var fetching = false
  private var scope = Companion.shared.scope
  private let link = Companion.shared
  private let directory = try? privateFolder("atlas")
  private var debounce: Task<Void, Never>?
  private var bucket: Square?
  private var routes: URL? { directory?.appendingPathComponent("routes.json") }
  var tile: Square { Square(center, Int(zoom.rounded())) }
  var pixels: Double { 160 * pow(2, zoom) }
  var coverage: Bool { images[tile] != nil }
  init() {
    if UserDefaults.standard.string(forKey: "atlasScope") != scope {
      clear()
      if let routes { try? FileManager.default.removeItem(at: routes) }
      UserDefaults.standard.set(scope, forKey: "atlasScope")
    }
    if let routes, UserDefaults.standard.string(forKey: "atlasScope") == scope,
      let data = try? Data(contentsOf: routes),
      let trails = try? JSONDecoder().decode([Trail].self, from: data)
    {
      saved = trails
    }
  }
  func account() {
    guard link.scope != scope else { return }
    scope = link.scope
    UserDefaults.standard.set(scope, forKey: "atlasScope")
    generation += 1
    busy = false
    saved = []
    rows = []
    selection = nil
    guide = nil
    points = []
    editing = false
    if let routes { try? FileManager.default.removeItem(at: routes) }
    clear()
  }
  func clear() {
    debounce?.cancel()
    bucket = nil
    queue = []
    images = [:]
    downloads = 0
    for url in files() { try? FileManager.default.removeItem(at: url) }
  }
  private func files() -> [URL] {
    guard let directory else { return [] }
    return
      ((try? FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).filter {
        $0.pathExtension == "jpg"
      }
  }
  func refresh(force: Bool = false) {
    guard force || bucket != tile else { return }
    bucket = tile
    let visible = tile.neighborhood
    images = images.filter { visible.contains($0.key) }
    for item in visible where images[item] == nil {
      if let path = directory?.appendingPathComponent(item.key).path,
        let image = UIImage(contentsOfFile: path)
      {
        images[item] = image
      }
    }
    debounce?.cancel()
    debounce = Task {
      try? await Task.sleep(nanoseconds: 350_000_000)
      guard !Task.isCancelled else { return }
      if downloads == 0 { queue = [] }
      let wanted = visible.filter { images[$0] == nil && !queue.contains($0) }
      queue.insert(contentsOf: wanted, at: 0)
      next()
    }
  }
  func download() {
    var requested = tile.neighborhood
    if let selection {
      for line in selection.paths {
        for p in line {
          let cell = Square(p, 14)
          if !requested.contains(cell) { requested.append(cell) }
          if requested.count >= 48 { break }
        }
        if requested.count >= 48 { break }
      }
    }
    failures = 0
    queue = requested.filter { cell in
      guard let url = directory?.appendingPathComponent(cell.key) else { return true }
      return !FileManager.default.fileExists(atPath: url.path)
    }
    downloads = queue.count
    next()
  }
  private func next() {
    guard !fetching, !queue.isEmpty else { return }
    guard link.reachable else {
      failures += queue.count
      downloads = 0
      queue = []
      return
    }
    fetching = true
    let cell = queue.removeFirst()
    let binding = scope
    link.send(["tile": [cell.z, cell.x, cell.y]]) { [weak self] answer in
      guard let self else { return }
      self.fetching = false
      if self.scope == binding, let bytes = answer["image"] as? Data,
        let image = UIImage(data: bytes), let directory = self.directory
      {
        if self.tile.neighborhood.contains(cell) { self.images[cell] = image }
        do {
          try bytes.write(to: directory.appendingPathComponent(cell.key), options: protectedWrite)
          let files = self.files()
          if files.count > 192 {
            let dated = files.map {
              (
                $0,
                (try? $0.resourceValues(forKeys: [.contentModificationDateKey])
                  .contentModificationDate) ?? .distantPast
              )
            }
            for pair in dated.sorted(by: { $0.1 < $1.1 }).prefix(files.count - 192) {
              try? FileManager.default.removeItem(at: pair.0)
            }
          }
        } catch { self.failures += 1 }
      } else {
        self.failures += 1
      }
      if self.downloads > 0 { self.downloads = self.queue.count }
      self.next()
    }
  }
  func lookup(_ op: String, at point: Geo? = nil, id: String = "", italian: Bool) {
    generation += 1
    let rev = generation
    busy = true
    rows = []
    let p = point ?? center
    link.send([
      "op": op, "q": input, "lat": p.lat, "lon": p.lon, "id": id, "tap": point != nil,
      "points": points.map { [$0.lon, $0.lat] },
    ]) { [weak self] response in
      guard let self, rev == self.generation else { return }
      self.busy = false
      if let bytes = response["rows"] as? Data,
        let results = try? JSONDecoder().decode([Trail].self, from: bytes)
      {
        self.rows = results
        if results.isEmpty { self.message = italian ? "Nessun risultato" : "No results" }
      } else if response["selected"] as? Bool != true {
        self.message =
          italian
          ? "Dati non disponibili. Verifica rete, accesso e ARET su iPhone."
          : "Unavailable. Check connection and open ARET on iPhone."
      }
    }
  }
  func pick(_ trail: Trail, send: Bool) {
    guard trail.navigable else { return }
    message = nil
    search = false
    editing = false
    busy = false
    generation += 1
    selection = trail
    points = (trail.points ?? []).compactMap(Geo.init)
    saved.removeAll { $0.id == trail.id }
    saved.insert(trail, at: 0)
    saved = Array(saved.prefix(12))
    if let routes {
      do {
        try JSONEncoder().encode(saved).write(to: routes, options: protectedWrite)
        UserDefaults.standard.set(scope, forKey: "atlasScope")
      } catch { failures += 1 }
    }
    if send { link.select(trail) }
    let path = trail.paths.flatMap { $0 }
    if let a = path.map(\.x).min(), let b = path.map(\.x).max(), let c = path.map(\.y).min(),
      let d = path.map(\.y).max()
    {
      following = false
      center = Geo.project((a + b) / 2, (c + d) / 2)
      zoom = min(16, max(9, log2(0.52 / max(0.000001, b - a, d - c))))
      refresh()
    }
  }
  func session(_ hike: Hike?) {
    data = false
    search = false
    editing = false
    details = false
    points = []
    selection = nil
    guide = nil
    following = true
    zoom = 14
    if let id = hike?.trailID, let trail = saved.first(where: { $0.id == id }) {
      selection = trail
      guide = Guide(trail)
    }
  }
  func locate(_ p: Geo, accuracy: Double) {
    if following {
      center = p
      refresh()
    }
    let wasOff = guide?.off
    guide?.update(p, accuracy: accuracy)
    if guide?.off == true && wasOff == false { WKInterfaceDevice.current().play(.notification) }
  }
}
