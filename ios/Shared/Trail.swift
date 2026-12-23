import Foundation

// Wire coordinates follow the ARET GeoJSON order. Unit Mercator avoids integer
// rounding when the crown changes scale between two native tile levels.
struct Geo: Codable, Equatable {
  var lon, lat: Double
  init(_ lon: Double, _ lat: Double) {
    self.lon = lon
    self.lat = lat
  }
  init?(_ pair: [Double]) {
    guard pair.count >= 2, (-180...180).contains(pair[0]), (-85...85).contains(pair[1]) else {
      return nil
    }
    self.init(pair[0], pair[1])
  }
  var x: Double { (lon + 180) / 360 }
  var y: Double { (1 - asinh(tan(max(-85.0511, min(85.0511, lat)) * .pi / 180)) / .pi) / 2 }
  static func project(_ x: Double, _ y: Double) -> Geo {
    Geo(x * 360 - 180, atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi)
  }
  var circumference: Double { 40075016.686 * cos(lat * .pi / 180) }
  func distance(_ b: Geo) -> Double { hypot(x - b.x, y - b.y) * circumference }
}

struct Trail: Codable, Identifiable {
  let id, title: String
  var lines: [[[Double]]]?
  var profile: [[Double]]?
  var length, ascent: Double?
  var minutes: Int?
  var grade, area: String?
  var complete: Bool?
  var points: [[Double]]?
  var navigable: Bool {
    guard let lines, !lines.isEmpty, complete != false else { return false }
    return lines.allSatisfy { $0.count > 1 && $0.allSatisfy { Geo($0) != nil } }
  }
  var paths: [[Geo]] { (lines ?? []).map { $0.compactMap(Geo.init) } }
}

// Project onto segments, never across gaps. On overlapping return legs use
// continuity, not the last vertex at the same coordinate.
struct Guide {
  struct Edge {
    let a, b: Geo
    let start, length: Double
  }
  var edges = [Edge]()
  var total = 0.0
  var progress: Double?
  var off = false
  var misses = 0
  var remaining: Double?
  var climbing: Double?
  let trail: Trail
  init(_ trail: Trail) {
    self.trail = trail
    for line in trail.paths {
      for (a, b) in zip(line, line.dropFirst()) {
        let d = a.distance(b)
        if d > 0 {
          edges.append(Edge(a: a, b: b, start: total, length: d))
          total += d
        }
      }
    }
  }
  mutating func update(_ p: Geo, accuracy: Double) {
    guard (0...50).contains(accuracy) else { return }
    var distance = Double.infinity
    var best = Double.infinity
    var at = 0.0
    for e in edges {
      let x = e.b.x - e.a.x
      let y = e.b.y - e.a.y
      let t = max(0, min(1, ((p.x - e.a.x) * x + (p.y - e.a.y) * y) / (x * x + y * y)))
      let d = hypot(e.a.x + x * t - p.x, e.a.y + y * t - p.y) * p.circumference
      let along = e.start + e.length * t
      let score =
        d + min(15, abs(along - (progress ?? 0)) * 0.03) + (along < (progress ?? 0) ? 0.1 : 0)
      if score < best {
        best = score
        distance = d
        at = along
      }
    }
    misses = distance > max(40, accuracy * 2) ? misses + 1 : 0
    if misses >= 2 { off = true } else if distance < 25 { off = false }
    remaining = nil
    climbing = nil
    guard !off, misses == 0, total > 0 else { return }
    progress = at
    let length = trail.length ?? total
    guard abs(length - total) < max(50, total * 0.1) else { return }
    let metre = length * at / total
    remaining = length - metre
    guard let samples = trail.profile, samples.count > 1, samples.allSatisfy({ $0.count >= 2 }),
      abs(samples.last![0] - length) < 60
    else { return }
    climbing = zip(samples, samples.dropFirst()).reduce(0) { sum, pair in
      let (a, b) = pair
      guard b[0] > metre, b[0] > a[0] else { return sum }
      return sum + max(0, b[1] - a[1]) * min(1, (b[0] - metre) / (b[0] - a[0]))
    }
  }
}

// Only the GPS owner advances the revision. A terminal frame is a tombstone.
struct Live: Codable {
  let hike: Hike
  let revision: Int
  let ended: Bool
  let route: String?
  let title: String?
  let scope: String
  let sent: Date
  func accepts(_ next: Live) -> Bool {
    guard next.scope == scope else { return false }
    if next.hike.id == hike.id {
      // Only an explicit resume of the phone file creates a later segment.
      return next.revision > revision && (!ended || next.hike.started > sent)
    }
    return next.hike.started > hike.started
  }
  func permits(_ id: String, _ version: Int, _ action: String) -> Bool {
    !ended && id == hike.id.uuidString && revision == version
      && (action == "finish" || action == (hike.runningSince == nil ? "resume" : "pause"))
  }
}
