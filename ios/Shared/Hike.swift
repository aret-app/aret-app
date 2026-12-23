import CoreLocation
import Foundation

// Same JSON date encoding and optional fields as Runner's private recording store.
// This is the entire sensor payload allowed across the bridge.
struct TrailPoint: Codable, Equatable {
  let lat: Double
  let lon: Double
  let elevation: Double?
  let time: Date

  var valid: Bool {
    (-90...90).contains(lat) && (-180...180).contains(lon)
      && (elevation?.isFinite ?? true) && time.timeIntervalSince1970.isFinite
  }
}

struct Hike: Codable, Equatable {
  let id: UUID
  let started: Date
  var runningSince: Date?
  var account: String?
  var trailID: String?
  var trailTitle: String?
  var active: TimeInterval = 0
  var last: TrailPoint?
  var anchor: Double?
  var metres: Double = 0
  var ascent: Double = 0
  var hasElevationPair = false
  var count = 0

  init(start: Date, id: UUID = UUID()) {
    self.id = id
    started = start
    runningSince = start
  }

  func seconds(at date: Date) -> TimeInterval {
    active + (runningSince.map { max(0, date.timeIntervalSince($0)) } ?? 0)
  }

  mutating func pause(_ date: Date) {
    active = seconds(at: date)
    runningSince = nil
    anchor = nil
  }

  mutating func resume(_ date: Date) {
    guard runningSince == nil else { return }
    runningSince = date
  }

  mutating func add(_ point: TrailPoint, accuracy: Double, distance: Double) -> Bool {
    guard let since = runningSince, point.time >= since, point.valid,
      (0...50).contains(accuracy), distance.isFinite, distance >= 0
    else { return false }
    if let previous = last {
      guard point.time > previous.time else { return false }
      if previous.time >= since { metres += distance }
    }
    if let elevation = point.elevation {
      if let anchor {
        hasElevationPair = true
        let delta = elevation - anchor
        if abs(delta) >= 3 {
          ascent += max(0, delta)
          self.anchor = elevation
        }
      } else {
        anchor = elevation
      }
    }
    last = point
    count += 1
    return true
  }
}

enum TrailError: Error { case invalid, busy, denied }

enum RecordingAccess {
  static func check(workoutAllowed: Bool, peerActive: Bool) throws {
    guard workoutAllowed else { throw TrailError.denied }
    guard !peerActive else { throw TrailError.busy }
  }
  static func useGPS(recording: Bool, emergency: Bool, authorized: Bool) -> Bool {
    authorized && (recording || emergency)
  }
}

func privateFolder(_ name: String) throws -> URL {
  let files = FileManager.default
  var dir = try files.url(
    for: .applicationSupportDirectory, in: .userDomainMask,
    appropriateFor: nil, create: true
  ).appendingPathComponent(name, isDirectory: true)
  try files.createDirectory(at: dir, withIntermediateDirectories: true)
  var values = URLResourceValues()
  values.isExcludedFromBackup = true
  try dir.setResourceValues(values)
  return dir
}

let protectedWrite: Data.WritingOptions = [
  .atomic, .completeFileProtectionUntilFirstUserAuthentication,
]

// Only complete, monotonically ordered recordings are committed. A receipt survives
// local deletion so a delayed WC retry cannot recreate a deleted activity.
enum PhoneInbox {
  static func accept(_ data: Data, id: UUID, count: Int, in directory: URL) throws -> Bool {
    let base = directory.appendingPathComponent(id.uuidString)
    let receipt = base.appendingPathExtension("received")
    let track = base.appendingPathExtension("jsonl")
    let files = FileManager.default
    if files.fileExists(atPath: receipt.path) { return false }
    guard count > 0, data.last == 10 else { throw TrailError.invalid }
    let decoder = JSONDecoder()
    var previous = Date.distantPast
    var total = 0
    for row in data.split(separator: 10) {
      let fix = try decoder.decode(TrailPoint.self, from: row)
      guard fix.valid, fix.time > previous else { throw TrailError.invalid }
      total += 1
      previous = fix.time
    }
    guard total == count else { throw TrailError.invalid }
    if files.fileExists(atPath: track.path) {
      guard try Data(contentsOf: track) == data else { throw TrailError.busy }
    } else {
      try data.write(to: track, options: protectedWrite)
    }
    try Data().write(to: receipt, options: protectedWrite)
    return true
  }
}

// A checkpoint and its optional point share a single append. Reopening truncates
// only an interrupted tail, before accepting any more samples.
#if !os(iOS)
  struct HikeJournal {
    let directory: URL
    var active: URL { directory.appendingPathComponent("current.log") }
    private struct Entry: Codable {
      let state: Hike
      let fix: Bool
      let horizontal: Double?
      let vertical: Double?
    }

    func write(_ hike: Hike, location: CLLocation? = nil) throws {
      var line = try JSONEncoder().encode(
        Entry(
          state: hike, fix: location != nil, horizontal: location?.horizontalAccuracy,
          vertical: location?.verticalAccuracy))
      line.append(10)
      if !FileManager.default.fileExists(atPath: active.path) {
        try line.write(to: active, options: protectedWrite)
        return
      }
      let file = try FileHandle(forWritingTo: active)
      defer { try? file.close() }
      let start = try file.seekToEnd()
      do { try file.write(contentsOf: line) } catch {
        try? file.truncate(atOffset: start)
        throw error
      }
    }

    func restore() throws -> Hike? {
      guard FileManager.default.fileExists(atPath: active.path) else { return nil }
      let data = try Data(contentsOf: active, options: .mappedIfSafe)
      guard let end = data.lastIndex(of: 10), let line = data[..<end].split(separator: 10).last
      else { throw TrailError.invalid }
      if end + 1 < data.count {
        let handle = try FileHandle(forWritingTo: active)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(end + 1))
      }
      return try JSONDecoder().decode(Entry.self, from: line).state
    }

    func pending(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".pending") }

    func forEachFix(_ consume: (CLLocation) async throws -> Void) async throws {
      let decoder = JSONDecoder()
      for line in try Data(contentsOf: active, options: .mappedIfSafe).split(separator: 10) {
        let entry = try decoder.decode(Entry.self, from: line)
        if entry.fix, let fix = entry.state.last {
          try await consume(
            CLLocation(
              coordinate: CLLocationCoordinate2D(latitude: fix.lat, longitude: fix.lon),
              altitude: fix.elevation ?? 0, horizontalAccuracy: entry.horizontal ?? -1,
              verticalAccuracy: entry.vertical ?? -1, timestamp: fix.time))
        }
      }
    }

    func finish(_ hike: Hike) throws -> URL? {
      guard hike.runningSince == nil, try restore()?.id == hike.id else { throw TrailError.invalid }
      var payload = Data()
      var total = 0
      let decoder = JSONDecoder()
      let encoder = JSONEncoder()
      for line in try Data(contentsOf: active, options: .mappedIfSafe).split(separator: 10) {
        let entry = try decoder.decode(Entry.self, from: line)
        guard entry.state.id == hike.id else { throw TrailError.invalid }
        if entry.fix, let point = entry.state.last {
          payload.append(try encoder.encode(point))
          payload.append(10)
          total += 1
        }
      }
      guard total == hike.count else { throw TrailError.invalid }
      let url = pending(hike.id)
      if total > 0 { try payload.write(to: url, options: protectedWrite) }
      try FileManager.default.removeItem(at: active)
      return total > 0 ? url : nil
    }

    func waiting(excluding queued: Set<String>) throws -> [URL] {
      try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter {
          $0.pathExtension == "pending"
            && !queued.contains($0.deletingPathExtension().lastPathComponent)
        }
    }
  }

#endif
