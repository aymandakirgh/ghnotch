import Foundation

// The oracle: runs the real Swift logic over hand-written inputs and writes the
// expectations the TypeScript and Rust ports are tested against.
// Usage: Oracle <inputs-dir> <out-dir>

// MARK: - Deterministic JSON writer (keys keep insertion order)

indirect enum J {
    case null
    case bool(Bool)
    case int(Int)
    case num(Double)
    case str(String)
    case arr([J])
    case obj([(String, J)])

    static func opt(_ s: String?) -> J { s.map(J.str) ?? .null }
    static func opt(_ d: Double?) -> J { d.map(J.num) ?? .null }

    func render(_ indent: Int = 0) -> String {
        let pad = String(repeating: "  ", count: indent + 1)
        let end = String(repeating: "  ", count: indent)
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .int(let i): return String(i)
        case .num(let d):
            guard d.isFinite else { return "null" }
            return d == d.rounded() && abs(d) < 1e15 && !(d == 0 && d.sign == .minus) ? String(Int(d)) : "\(d)"
        case .str(let s): return J.quote(s)
        case .arr(let items):
            if items.isEmpty { return "[]" }
            // Scalars stay on one line so a 560-row grid stays reviewable.
            if items.allSatisfy({ $0.isScalar }) {
                return "[" + items.map { $0.render() }.joined(separator: ", ") + "]"
            }
            return "[\n" + items.map { pad + $0.render(indent + 1) }.joined(separator: ",\n") + "\n" + end + "]"
        case .obj(let pairs):
            if pairs.isEmpty { return "{}" }
            if pairs.allSatisfy({ $0.1.isScalar }) {
                return "{" + pairs.map { J.quote($0.0) + ": " + $0.1.render() }.joined(separator: ", ") + "}"
            }
            return "{\n" + pairs.map { pad + J.quote($0.0) + ": " + $0.1.render(indent + 1) }
                .joined(separator: ",\n") + "\n" + end + "}"
        }
    }

    var isScalar: Bool {
        switch self {
        case .arr, .obj: return false
        default: return true
        }
    }

    static func quote(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                // Control characters and line/paragraph separators are escaped so diffs stay readable.
                if scalar.value < 0x20 || scalar.value == 0x7F || scalar.value == 0x2028 || scalar.value == 0x2029
                    || (0x80...0x9F).contains(scalar.value) {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}

// MARK: - Input helpers

typealias Dict = [String: Any]

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("oracle: " + message + "\n").utf8))
    exit(2)
}

func bail<T>(_ message: String) -> T { fail(message) }

func loadInput(_ dir: String, _ name: String) -> Dict {
    let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
    guard let data = try? Data(contentsOf: url),
          let object = (try? JSONSerialization.jsonObject(with: data)) as? Dict else {
        fail("cannot read \(url.path)")
    }
    return object
}

func list(_ d: Dict, _ key: String) -> [Any] { (d[key] as? [Any]) ?? bail("missing array \(key)") }
func dicts(_ d: Dict, _ key: String) -> [Dict] { list(d, key).map { ($0 as? Dict) ?? bail("\(key): not an object") } }
func strings(_ d: Dict, _ key: String) -> [String] { list(d, key).map { ($0 as? String) ?? bail("\(key): not a string") } }
func string(_ d: Dict, _ key: String) -> String? { d[key] as? String }

/// Numbers may be written as the strings "nan", "inf", "-inf" (JSON has no such literals).
func number(_ d: Dict, _ key: String) -> Double? {
    if let s = d[key] as? String {
        switch s {
        case "nan": return .nan
        case "inf": return .infinity
        case "-inf": return -.infinity
        default: fail("\(key): bad number string \(s)")
        }
    }
    return (d[key] as? NSNumber)?.doubleValue
}

func echoNumber(_ d: Dict, _ key: String) -> J {
    if let s = d[key] as? String { return .str(s) }
    return J.opt(number(d, key))
}

func write(_ outDir: String, _ name: String, _ about: String, _ cases: [J], extra: [(String, J)] = []) {
    let doc = J.obj([("fixture", .str(name)), ("about", .str(about))] + extra + [("cases", .arr(cases))])
    let url = URL(fileURLWithPath: outDir).appendingPathComponent(name + ".json")
    do { try (doc.render() + "\n").write(to: url, atomically: true, encoding: .utf8) } catch { fail("\(error)") }
}

// MARK: - arithmetic

func genArithmetic(_ input: Dict, _ out: String) {
    let cases = strings(input, "inputs").map { text in
        J.obj([("input", .str(text)), ("expected", J.opt(ArithmeticEvaluator.evaluate(text)))])
    }
    write(out, "arithmetic", "ArithmeticEvaluator.evaluate: expected is a number, or null when Swift returns nil.", cases)
}

// MARK: - commands

func genCommands(_ input: Dict, _ out: String) {
    let parser = CommandParser()
    let cases = strings(input, "inputs").map { text -> J in
        let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["date", "time", "now"].contains(lowered) { fail("clock-dependent input not allowed: \(text)") }
        guard let result = parser.parse(text) else {
            return .obj([("input", .str(text)), ("output", .null), ("handledLocally", .null)])
        }
        return .obj([("input", .str(text)), ("output", .str(result.output)), ("handledLocally", .bool(result.handledLocally))])
    }
    write(out, "commands", "CommandParser.parse: output and handledLocally are both null when Swift returns nil (empty input).", cases,
          extra: [("helpText", .str(CommandParser.helpText))])
}

// MARK: - sse

func hexBytes(_ hex: String) -> [UInt8] {
    var bytes: [UInt8] = []
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        guard let byte = UInt8(hex[index..<next], radix: 16) else { fail("bad hex \(hex)") }
        bytes.append(byte)
        index = next
    }
    return bytes
}

func eventJSON(_ e: SSEEvent) -> J {
    .obj([("event", .opt(e.event)), ("data", .str(e.data)), ("id", .opt(e.id))])
}

func genSSE(_ input: Dict, _ out: String) {
    let cases = dicts(input, "cases").map { c -> J in
        var chunks: [[UInt8]] = []
        if let texts = c["chunks"] as? [String] {
            chunks = texts.map { Array($0.utf8) }
        } else if let hexes = c["chunksHex"] as? [String] {
            chunks = hexes.map(hexBytes)
        } else if let text = c["text"] as? String {
            let bytes = Array(text.utf8)
            if c["bytewise"] as? Bool == true {
                chunks = bytes.map { [$0] }
            } else {
                var cuts = ((c["cuts"] as? [Int]) ?? []).sorted()
                cuts.append(bytes.count)
                var start = 0
                for cut in cuts {
                    chunks.append(Array(bytes[start..<cut]))
                    start = cut
                }
            }
        } else { fail("sse case without chunks") }
        var parser = SSEParser()
        let perChunk = chunks.map { parser.feed(Data($0)).map(eventJSON) }
        let finish = c["finish"] as? Bool ?? true
        let tail = finish ? parser.finish().map(eventJSON) : []
        return .obj([
            ("name", .str(string(c, "name") ?? "")),
            ("chunks", .arr(chunks.map { .str(Data($0).base64EncodedString()) })),
            ("perChunk", .arr(perChunk.map { .arr($0) })),
            ("finish", .bool(finish)),
            ("finishEvents", .arr(tail)),
        ])
    }
    write(out, "sse", "SSEParser: chunks are base64 bytes fed in order; perChunk is what each feed returned; finishEvents is what finish() returned (empty when finish is false).", cases)
}

// MARK: - chat decoder

func genChat(_ input: Dict, _ out: String) {
    let cases = dicts(input, "cases").map { c -> J in
        let data = string(c, "data") ?? bail("chat case without data")
        let item = ChatStreamDecoder.decode(SSEEvent(event: string(c, "event"), data: data, id: nil))
        let expected: J
        switch item {
        case .none: expected = .null
        case .some(.delta(let t)): expected = .obj([("type", .str("delta")), ("text", .str(t))])
        case .some(.done): expected = .obj([("type", .str("done"))])
        case .some(.error(let t)): expected = .obj([("type", .str("error")), ("text", .str(t))])
        }
        return .obj([("name", .str(string(c, "name") ?? "")), ("data", .str(data)), ("expected", expected)])
    }
    write(out, "chat-decoder", "ChatStreamDecoder.decode on one SSE event data string; expected is null when nothing is shown.", cases)
}

// MARK: - history

func historyState(_ h: CommandHistory) -> [(String, J)] {
    [("entries", .arr(h.entries.map(J.str))), ("cursor", h.cursor.map(J.int) ?? .null)]
}

func genHistory(_ input: Dict, _ out: String) {
    var cases: [J] = []
    for c in dicts(input, "sequences") {
        var history = CommandHistory(entries: (c["entries"] as? [String]) ?? [])
        var steps: [J] = [.obj([("op", .str("init"))] + historyState(history))]
        for op in dicts(c, "ops") {
            let name = string(op, "op") ?? bail("history op")
            var result: J = .null
            switch name {
            case "add": history.add(string(op, "value") ?? "")
            case "previous": result = .opt(history.previous(currentInput: string(op, "input") ?? ""))
            case "next": result = .opt(history.next())
            case "reset": history.resetNavigation()
            default: fail("unknown history op \(name)")
            }
            steps.append(.obj([("op", .str(name)), ("value", .opt(string(op, "value") ?? string(op, "input"))),
                               ("result", result)] + historyState(history)))
        }
        cases.append(.obj([("name", .str(string(c, "name") ?? "")),
                           ("initialEntries", .arr(((c["entries"] as? [String]) ?? []).map(J.str))),
                           ("steps", .arr(steps))]))
    }

    // Privacy sequences: several stores on one defaults suite, as the bar and Settings hold them.
    var privacy: [J] = []
    for c in dicts(input, "privacy") {
        let suite = "oracle." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { fail("no defaults suite") }
        var stores: [String: CommandHistoryStore] = [:]
        func stored() -> J {
            guard let data = defaults.data(forKey: CommandHistoryStore.storageKey),
                  let decoded = try? JSONDecoder().decode([String].self, from: data) else { return .null }
            return .arr(decoded.map(J.str))
        }
        var steps: [J] = []
        for op in dicts(c, "ops") {
            let name = string(op, "op") ?? bail("privacy op")
            let storeName = string(op, "store")
            var result: J = .null
            switch name {
            case "open":
                stores[storeName!] = CommandHistoryStore(defaults: defaults, persist: op["persist"] as? Bool ?? true)
            case "add": stores[storeName!]!.add(string(op, "value") ?? "")
            case "previous": result = .opt(stores[storeName!]!.previous(currentInput: string(op, "input") ?? ""))
            case "next": result = .opt(stores[storeName!]!.next())
            case "setPersist": stores[storeName!]!.persist = op["value"] as? Bool ?? true
            case "clear": stores[storeName!]!.clear()
            case "forget": CommandHistoryStore.forget(in: defaults)
            default: fail("unknown privacy op \(name)")
            }
            var row: [(String, J)] = [("op", .str(name)), ("store", .opt(storeName))]
            if let v = op["value"] { row.append(("value", (v as? Bool).map(J.bool) ?? .opt(v as? String))) }
            if let v = string(op, "input") { row.append(("input", .str(v))) }
            if let p = op["persist"] as? Bool { row.append(("persist", .bool(p))) }
            row.append(("result", result))
            if let storeName, let store = stores[storeName] {
                row.append(("entries", .arr(store.history.entries.map(J.str))))
            }
            row.append(("stored", stored()))
            steps.append(.obj(row))
        }
        defaults.removePersistentDomain(forName: suite)
        privacy.append(.obj([("name", .str(string(c, "name") ?? "")), ("steps", .arr(steps))]))
    }
    write(out, "history", "CommandHistory ops (cases) and CommandHistoryStore privacy sequences. stored is the JSON array in UserDefaults, or null when the key is absent.",
          cases, extra: [("maxEntries", .int(CommandHistory.maxEntries)), ("privacy", .arr(privacy))])
}

// MARK: - machine

func parseState(_ d: Dict) -> NotchState {
    switch string(d, "kind") ?? "" {
    case "collapsed": return .collapsed
    case "expanded": return .expanded
    case "peek": return .peek(PeekContent(id: string(d, "id") ?? "", duration: number(d, "duration")))
    case "activity": return .activity(ActivityID(raw: string(d, "id") ?? ""))
    case "hud": return .hud(parseHUD(string(d, "hud") ?? ""))
    default: fail("bad state \(d)")
    }
}

func parseHUD(_ s: String) -> HUDKind {
    switch s {
    case "volume": return .volume
    case "brightness": return .brightness
    case "keyboardBacklight": return .keyboardBacklight
    case "capsLock": return .capsLock
    case "charging": return .charging
    default: fail("bad hud \(s)")
    }
}

func parseKind(_ s: String) -> TransientKind {
    switch s {
    case "peek": return .peek
    case "hud": return .hud
    case "activity": return .activity
    default: fail("bad transient kind \(s)")
    }
}

func parseEvent(_ d: Dict) -> NotchEvent {
    switch string(d, "kind") ?? "" {
    case "hoverEnter": return .hoverEnter
    case "hoverExit": return .hoverExit
    case "tap": return .tap
    case "escape": return .escape
    case "clickAway": return .clickAway
    case "swipe":
        switch string(d, "direction") ?? "" {
        case "up": return .swipe(.up)
        case "down": return .swipe(.down)
        case "left": return .swipe(.left)
        case "right": return .swipe(.right)
        default: fail("bad swipe")
        }
    case "peekPosted": return .peekPosted(PeekContent(id: string(d, "id") ?? "", duration: number(d, "duration")))
    case "activityPosted": return .activityPosted(ActivityID(raw: string(d, "id") ?? ""))
    case "activityDismissed": return .activityDismissed(ActivityID(raw: string(d, "id") ?? ""))
    case "hudEvent": return .hudEvent(parseHUD(string(d, "hud") ?? ""))
    case "timeout": return .timeout(parseKind(string(d, "transient") ?? ""))
    default: fail("bad event \(d)")
    }
}

func stateJSON(_ s: NotchState) -> J {
    switch s {
    case .collapsed: return .obj([("kind", .str("collapsed"))])
    case .expanded: return .obj([("kind", .str("expanded"))])
    case .peek(let p): return .obj([("kind", .str("peek")), ("id", .str(p.id)), ("duration", .opt(p.duration))])
    case .activity(let id): return .obj([("kind", .str("activity")), ("id", .str(id.raw))])
    case .hud(let k):
        let name: String
        switch k {
        case .volume: name = "volume"
        case .brightness: name = "brightness"
        case .keyboardBacklight: name = "keyboardBacklight"
        case .capsLock: name = "capsLock"
        case .charging: name = "charging"
        }
        return .obj([("kind", .str("hud")), ("hud", .str(name))])
    }
}

func genMachine(_ input: Dict, _ out: String) {
    let states = dicts(input, "states")
    let events = dicts(input, "events")
    let resting = list(input, "resting").map { $0 as? String }
    let pinnedValues = list(input, "pinned").map { ($0 as? Bool) ?? false }
    var rows: [J] = []
    for stateInput in states {
        for eventInput in events {
            for pinned in pinnedValues {
                for rest in resting {
                    let t = NotchStateMachine.transition(
                        from: parseState(stateInput), on: parseEvent(eventInput),
                        pinned: pinned, resting: rest.map { ActivityID(raw: $0) })
                    rows.append(.obj([
                        ("state", .obj(stateInput.sortedPairs())), ("event", .obj(eventInput.sortedPairs())),
                        ("pinned", .bool(pinned)), ("resting", .opt(rest)),
                        ("next", stateJSON(t.next)), ("autoDismissAfter", .opt(t.autoDismissAfter)),
                    ]))
                }
            }
        }
    }
    let d = TransientDurations.standard
    write(out, "machine", "NotchStateMachine.transition over the full grid of states x events x pinned x resting, standard durations. autoDismissAfter is seconds or null.",
          rows, extra: [("durations", .obj([("peek", .num(d.peek)), ("hud", .num(d.hud)), ("activity", .num(d.activity))]))])
}

extension Dict {
    /// Input objects echoed back with a stable key order.
    func sortedPairs() -> [(String, J)] {
        let order = ["kind", "id", "duration", "hud", "direction", "transient"]
        return keys.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
            .map { key in
                let v = self[key]
                if let s = v as? String { return (key, .str(s)) }
                if let n = v as? NSNumber { return (key, .num(n.doubleValue)) }
                return (key, .null)
            }
    }
}

// MARK: - now playing

func genNowPlaying(_ input: Dict, _ out: String) {
    func state(_ c: Dict) -> NowPlayingState {
        NowPlayingState(title: "Song", artist: "Artist", album: "Album",
                        elapsed: number(c, "elapsed") ?? 0, duration: number(c, "duration") ?? 0,
                        isPlaying: c["playing"] as? Bool ?? false, bundleID: "com.example.player")
    }
    var cases: [J] = []
    for c in dicts(input, "interpolatedElapsed") {
        let s = state(c)
        let since = number(c, "sinceCapture") ?? 0
        cases.append(.obj([("fn", .str("interpolatedElapsed")), ("elapsed", echoNumber(c, "elapsed")), ("duration", echoNumber(c, "duration")),
                           ("playing", .bool(c["playing"] as? Bool ?? false)), ("sinceCapture", echoNumber(c, "sinceCapture")),
                           ("expected", .num(NowPlayingLogic.interpolatedElapsed(s, sinceCapture: since)))]))
    }
    for c in dicts(input, "progress") {
        let s = state(c)
        let since = number(c, "sinceCapture") ?? 0
        cases.append(.obj([("fn", .str("progress")), ("elapsed", echoNumber(c, "elapsed")), ("duration", echoNumber(c, "duration")),
                           ("playing", .bool(c["playing"] as? Bool ?? false)), ("sinceCapture", echoNumber(c, "sinceCapture")),
                           ("expected", .num(NowPlayingLogic.progress(s, sinceCapture: since)))]))
    }
    for c in dicts(input, "timeLabel") {
        cases.append(.obj([("fn", .str("timeLabel")), ("seconds", echoNumber(c, "seconds")),
                           ("expected", .str(NowPlayingLogic.timeLabel(number(c, "seconds") ?? 0)))]))
    }
    for c in dicts(input, "marqueeOffset") {
        let v = NowPlayingLogic.marqueeOffset(
            textWidth: number(c, "textWidth") ?? 0, containerWidth: number(c, "containerWidth") ?? 0,
            gap: number(c, "gap") ?? 0, speed: number(c, "speed") ?? 0, elapsed: number(c, "elapsed") ?? 0)
        cases.append(.obj([("fn", .str("marqueeOffset")), ("textWidth", echoNumber(c, "textWidth")),
                           ("containerWidth", echoNumber(c, "containerWidth")), ("gap", echoNumber(c, "gap")),
                           ("speed", echoNumber(c, "speed")), ("elapsed", echoNumber(c, "elapsed")), ("expected", .num(v))]))
    }
    write(out, "nowplaying", "NowPlayingLogic: fn selects the function. Numbers given as the strings nan/inf/-inf are echoed as strings. -0 results are written as -0.0.", cases)
}

// MARK: - battery

func genBattery(_ input: Dict, _ out: String) {
    let cases = dicts(input, "cases").map { c -> J in
        let minutes = c["minutes"] as? Int
        let snapshot = BatterySnapshot(percent: c["percent"] as? Int ?? 50, isCharging: c["charging"] as? Bool ?? false,
                                       isPluggedIn: c["pluggedIn"] as? Bool ?? false, minutesRemaining: minutes,
                                       hasBattery: c["hasBattery"] as? Bool ?? true)
        return .obj([("hasBattery", .bool(snapshot.hasBattery)), ("charging", .bool(snapshot.isCharging)),
                     ("minutes", minutes.map(J.int) ?? .null), ("expected", .opt(snapshot.timeDescription))])
    }
    write(out, "battery", "BatterySnapshot.timeDescription; expected is null when Swift returns nil.", cases)
}

// MARK: - motion

func genMotion(_ out: String) {
    func round9(_ v: Double) -> Double { (v * 1e9).rounded() / 1e9 }
    let names: [(MotionRole, String)] = [
        (.open, "open"), (.close, "close"), (.hoverIn, "hoverIn"), (.hoverOut, "hoverOut"), (.press, "press"),
        (.widen, "widen"), (.retract, "retract"), (.contentIn, "contentIn"), (.contentOut, "contentOut"),
    ]
    precondition(names.count == MotionRole.allCases.count, "a MotionRole is missing from the oracle")
    let cases = names.map { role, name -> J in
        let spec = MotionTuning.spec(for: role)
        let target = MotionTargets.target(for: role)
        let response = SpringResponse.simulate(spec)
        return .obj([
            ("role", .str(name)), ("response", .num(spec.response)), ("dampingFraction", .num(spec.dampingFraction)),
            ("stiffness", .num(round9(spec.stiffness))), ("damping", .num(round9(spec.damping))),
            ("overshootPercent", .num(round9(response.overshootPercent))), ("settleSeconds", .num(round9(response.settleSeconds))),
            ("target", .obj([("overshootMin", .num(target.overshootMin)), ("overshootMax", .num(target.overshootMax)),
                             ("settleMax", .num(target.settleMax))])),
            ("meetsTarget", .bool(response.meets(target))),
        ])
    }
    let constants: [(String, Double)] = [
        ("contentInDelay", MotionTuning.contentInDelay), ("contentBlur", MotionTuning.contentBlur),
        ("contentScaleX", MotionTuning.contentScaleX), ("hoverScale", MotionTuning.hoverScale),
        ("pressScale", MotionTuning.pressScale), ("hoverShadowFade", MotionTuning.hoverShadowFade),
        ("microDuration", MotionTuning.microDuration), ("reduceMotionDuration", MotionTuning.reduceMotionDuration),
        ("chunkFadeDuration", MotionTuning.chunkFadeDuration), ("chunkBlur", MotionTuning.chunkBlur),
        ("thinkingSweepPeriod", MotionTuning.thinkingSweepPeriod), ("orbBreathPeriod", MotionTuning.orbBreathPeriod),
        ("orbBreathDepth", MotionTuning.orbBreathDepth), ("orbPulseGain", MotionTuning.orbPulseGain),
        ("orbPulseDecay", MotionTuning.orbPulseDecay), ("band", MotionTargets.band),
    ]
    write(out, "motion", "MotionTuning springs with SpringResponse.simulate (RK4, step 0.0002, horizon 4 s) per role; simulated values rounded to 9 decimals.",
          cases, extra: [("constants", .obj(constants.map { ($0.0, J.num($0.1)) }))])
}

// MARK: - main

@main
struct Oracle {
    static func main() {
        let args = CommandLine.arguments
        guard args.count == 3 else { fail("usage: Oracle <inputs-dir> <out-dir>") }
        let inputs = args[1], out = args[2]
        genArithmetic(loadInput(inputs, "arithmetic.json"), out)
        genCommands(loadInput(inputs, "commands.json"), out)
        genSSE(loadInput(inputs, "sse.json"), out)
        genChat(loadInput(inputs, "chat-decoder.json"), out)
        genHistory(loadInput(inputs, "history.json"), out)
        genMachine(loadInput(inputs, "machine.json"), out)
        genNowPlaying(loadInput(inputs, "nowplaying.json"), out)
        genBattery(loadInput(inputs, "battery.json"), out)
        genMotion(out)
    }
}
