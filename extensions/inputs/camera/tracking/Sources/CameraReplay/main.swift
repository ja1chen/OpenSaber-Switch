import Foundation
import SaberCore
import CameraTracking

// Optional local input only. Prints aggregate metrics, never landmarks or identifiers.
struct Row: Decodable { var input: FusionInput }
struct Counts: Codable {
    var visible = 0, eligible = 0, transitions = 0
    var previous = false
    mutating func add(visible: Bool, eligible: Bool) {
        if visible { self.visible += 1 }; if eligible { self.eligible += 1 }
        if previous != visible { transitions += 1 }; previous = visible
    }
}
struct Result: Codable {
    var checks: Int, failures: [String], observations: Int, ticks: Int
    var left: Counts, right: Counts, referenceLeft: Counts, referenceRight: Counts
}
guard CommandLine.arguments.count == 2 else {
    fputs("Usage: CameraReplay /path/to/local/observations.jsonl\n", stderr); exit(2)
}
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let rows = try data.split(separator: 10).map { try JSONDecoder().decode(Row.self, from: Data($0)) }
let events = rows.compactMap { row -> (HandObservationFrame, ObservationHeader)? in
    guard case .visual(var frame, let header) = row.input else { return nil }
    // The reference recording may be from another device; use its saved host mapping.
    frame.captureTime = header.effectiveTime; frame.callbackTime = header.hostArrivalTime
    frame.previewJPEG = nil
    return (frame, header)
}.sorted { $0.1.hostArrivalTime < $1.1.hostArrivalTime }
guard let first = events.first, let last = events.last else { fputs("No visual observations\n", stderr); exit(2) }
var config = FusionConfiguration(); config.imuEnabled = false; config.maximumHitAge = 0.25
var reference = GripFusionEngine(configuration: config), renderer = GripRendering(), tracking = CameraTracking()
var left = Counts(), right = Counts(), referenceLeft = Counts(), referenceRight = Counts()
var failures = [String](), index = 0, checks = 0
let ticks = Int(ceil((last.1.hostArrivalTime-first.1.hostArrivalTime+0.6)*60))
for tick in 0..<ticks {
    let now = first.1.hostArrivalTime+Double(tick)/60
    while index < events.count && events[index].1.hostArrivalTime <= now {
        let event = events[index]
        _ = tracking.ingest(event.0, arrival: event.1.hostArrivalTime)
        _ = reference.ingest(.visual(event.0, event.1))
        index += 1
    }
    let packet = tracking.packet(now: now, wallTime: now)
    left.add(visible: packet?.left != nil, eligible: packet?.left?.eligible == true)
    right.add(visible: packet?.right != nil, eligible: packet?.right?.eligible == true)
    if let snapshot = reference.snapshot(now: now) {
        let frame = renderer.frame(snapshot, configuration: config)
        referenceLeft.add(visible: frame.sabers.contains { $0.side == .left }, eligible: false)
        referenceRight.add(visible: frame.sabers.contains { $0.side == .right }, eligible: false)
    }
    for hand in [packet?.left, packet?.right].compactMap({ $0 }) {
        checks += 1
        if hand.age_ms > 350 || (hand.eligible && hand.age_ms > 250) { failures.append("observationAgeExceeded") }
    }
}
checks += 2
if left.previous || right.previous { failures.append("streamDidNotExpire") }
if index != events.count { failures.append("incompleteReplay") }
let result = Result(checks: checks, failures: failures, observations: events.count, ticks: ticks,
    left: left, right: right, referenceLeft: referenceLeft, referenceRight: referenceRight)
let bytes = try JSONEncoder().encode(result)
print("CAMERA_REPLAY_RESULT " + String(decoding: bytes, as: UTF8.self))
exit(failures.isEmpty ? 0 : 1)
