import CoreLocation
// Foundation/CoreLocation host checks. No system workout, radio, position or phone call.
import Foundation

func check(_ value: Bool, _ why: String) {
  precondition(value, why)
}
func expectFailure(_ action: () throws -> Void) {
  do {
    try action()
    fatalError("Expected failure")
  } catch {}
}
expectFailure { try RecordingAccess.check(workoutAllowed: false, peerActive: false) }
expectFailure { try RecordingAccess.check(workoutAllowed: true, peerActive: true) }
try RecordingAccess.check(workoutAllowed: true, peerActive: false)
check(!RecordingAccess.useGPS(recording: true, emergency: false, authorized: false), "denied GPS")
check(
  !RecordingAccess.useGPS(recording: false, emergency: false, authorized: true), "pause stops GPS")
check(RecordingAccess.useGPS(recording: false, emergency: true, authorized: true), "foreground SOS")
let files = FileManager.default
let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try files.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? files.removeItem(at: root) }
let store = HikeJournal(directory: root)
let start = Date(timeIntervalSince1970: 1_700_000_000)
var state = Hike(start: start)
try store.write(state)
check(try store.restore() == state, "start")
func add(_ seconds: Double, _ elevation: Double?, accuracy: Double = 4) throws -> Bool {
  let fix = TrailPoint(
    lat: 45, lon: 9, elevation: elevation, time: start.addingTimeInterval(seconds))
  guard state.add(fix, accuracy: accuracy, distance: 11) else { return false }
  let location = CLLocation(
    coordinate: .init(latitude: fix.lat, longitude: fix.lon), altitude: elevation ?? 0,
    horizontalAccuracy: accuracy, verticalAccuracy: elevation == nil ? -1 : 2, timestamp: fix.time)
  try store.write(state, location: location)
  return true
}
check(try !add(-1, 20), "cached")
check(try !add(1, nil, accuracy: 90), "poor GPS")
check(try add(1, 100), "first")
check(try !add(1, 200), "duplicate")
check(try add(4, 102), "noise")
check(try add(8, 109), "climb")
state.pause(start.addingTimeInterval(10))
try store.write(state)
check(try !add(11, 900), "pause")
check(state.seconds(at: start.addingTimeInterval(20)) == 10, "active duration")
let handle = try FileHandle(forWritingTo: store.active)
try handle.seekToEnd()
try handle.write(contentsOf: Data("{".utf8))
try handle.close()
check(try store.restore() == state, "interruption")
state.resume(start.addingTimeInterval(22))
try store.write(state)
check(try add(23, 300), "resume")
check(state.metres == 22 && state.ascent == 9, "no pause jump")
state.pause(start.addingTimeInterval(27))
try store.write(state)
check(state.active == 15, "duration")
let pending = try store.finish(state)!
check(try store.restore() == nil, "closed")
check(
  try store.waiting(excluding: []).map { $0.lastPathComponent } == [pending.lastPathComponent],
  "disconnected")
check(try store.waiting(excluding: [state.id.uuidString]).isEmpty, "in flight")
let data = try Data(contentsOf: pending)
let keys =
  try JSONSerialization.jsonObject(with: data.split(separator: 10).first!) as! [String: Any]
check(Set(keys.keys) == ["lat", "lon", "elevation", "time"], "payload whitelist")
expectFailure { _ = try PhoneInbox.accept(data.dropLast(), id: state.id, count: 4, in: root) }
expectFailure { _ = try PhoneInbox.accept(data, id: state.id, count: 3, in: root) }
check(try PhoneInbox.accept(data, id: state.id, count: 4, in: root), "import")
check(try !PhoneInbox.accept(data, id: state.id, count: 4, in: root), "redelivery")
let file = root.appendingPathComponent(state.id.uuidString + ".jsonl")
try files.removeItem(at: file)
check(try !PhoneInbox.accept(data, id: state.id, count: 4, in: root), "deleted")
check(!files.fileExists(atPath: file.path), "deleted stays deleted")
var empty = Hike(start: start)
try store.write(empty)
empty.pause(start.addingTimeInterval(5))
try store.write(empty)
check(try store.finish(empty) == nil, "no empty track")
print("Watch journal, GPS, pause, recovery, offline queue, privacy, import and deletion passed.")

let ridge = Trail(
  id: "plan:1", title: "Fixture", lines: [[[10, 44], [10.01, 44], [10, 44]]],
  profile: [[0, 100], [801, 200], [1602, 100]], length: 1602)
var guide = Guide(ridge)
guide.update(Geo(10.005, 44), accuracy: 5)
precondition(abs(guide.remaining! - 1201.5) < 2 && abs(guide.climbing! - 50) < 1)
guide.update(Geo(10.01, 44), accuracy: 5)
guide.update(Geo(10, 44.01), accuracy: 6)
precondition(!guide.off && guide.remaining == nil)
guide.update(Geo(10, 44.01), accuracy: 6)
precondition(guide.off)
guide.update(Geo(10.01, 44), accuracy: 5)
precondition(!guide.off)
let geo = Geo(10.4, 44.1)
precondition(geo.distance(Geo.project(geo.x, geo.y)) < 0.001)
let fixture = Hike(start: Date())
func frame(_ v: Int, _ end: Bool = false) -> Live {
  Live(hike: fixture, revision: v, ended: end, route: nil, title: nil, scope: "A", sent: Date())
}
precondition(
  frame(1).accepts(frame(2)) && !frame(2).accepts(frame(2)) && !frame(3, true).accepts(frame(4)))
precondition(
  frame(1).permits(fixture.id.uuidString, 1, "pause")
    && !frame(2).permits(fixture.id.uuidString, 1, "finish"))
print("Mercator, projection, off-route hysteresis, revisions and terminal state passed")
let invalidTrail = Trail(id: "bad", title: "gap", lines: [[[10, 44], [181, 44]]])
check(!invalidTrail.navigable, "reject out-of-range coordinates")
let incomplete = Trail(id: "route:2", title: "missing ways", lines: ridge.lines, complete: false)
check(!incomplete.navigable, "never guide over missing ways")
let anotherAccount = Live(
  hike: fixture, revision: 4, ended: false, route: nil, title: nil, scope: "B", sent: Date())
check(!frame(1).accepts(anotherAccount), "different account")
check(!frame(2, true).permits(fixture.id.uuidString, 2, "finish"), "no second stop")
let recovered = try JSONDecoder().decode(Live.self, from: JSONEncoder().encode(frame(3, true)))
check(!recovered.accepts(frame(4)), "terminal replay after cold launch")
guide.update(Geo(10.005, 44), accuracy: 5)
check(abs((guide.remaining ?? 0) - 400) < 3, "stay on return leg")
guide.update(Geo(10, 44), accuracy: 5)
check((guide.remaining ?? 1000) < 2, "return to start")
print("Return leg, account boundaries, geometry rejection and replay passed")
