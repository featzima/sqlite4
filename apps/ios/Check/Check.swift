import Foundation

/// How many answers were compared with SQLite's, how many differ, and the first line that does.
struct Outcome: Identifiable, Sendable {
    let id: String
    let lines: Int
    let wrong: Int
    var first: String?

    var text: String { "\(id): \(lines) lines, \(wrong) differ" + (first.map { "\n  " + $0 } ?? "") }
}

/// The commands of tests/codec in Swift, on the cases that apps/build.sh made.
enum Check {
    static func run() -> [Outcome] {
        [
            compare("read-varints") { line in
                Records.integer(in: unhex(line)).map { "\($0.value) \($0.size)" } ?? "short"
            },
            compare("write-varints") { hex(Records.bytes(of: UInt64($0)!)) },
            compare("read-rows") { line in
                let parts = line.split(separator: " ", omittingEmptySubsequences: false)
                return Records.row(of: unhex(parts[1]), wanted: Int(parts[0])!)?.map(print).joined(separator: " ") ?? "damaged"
            },
            compare("write-rows") { line in hex(Records.record(of: line.split(separator: " ").map(parse))!) },
            shortThreads(),
            misuse(),
        ]
    }

    private static func lines(_ name: String) -> [Substring] {
        let file = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "cases")!
        var lines = try! String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
        lines.removeLast()
        return lines
    }

    private static func compare(_ name: String, _ answer: (Substring) -> String) -> Outcome {
        let given = lines(name + ".in"), expected = lines(name + ".out")
        precondition(given.count == expected.count)
        let wrong = given.indices.filter { answer(given[$0]) != expected[$0] }
        return Outcome(id: name, lines: given.count, wrong: wrong.count, first: wrong.first.map { String(given[$0]) })
    }

    /// Threads that live for one row each, since the library keeps memory for every thread that calls it.
    private static func shortThreads() -> Outcome {
        let row: [Value] = [.integer(1), .real(-2.5), .null, .text(Array("naïve".utf8)), .blob([0, 255])]
        let right = Counter()
        for _ in 0..<500 {
            let group = DispatchGroup()
            for _ in 0..<4 {
                group.enter()
                Thread {
                    if Records.row(of: Records.record(of: row)!) == row { right.add() }
                    group.leave()
                }.start()
            }
            group.wait()
        }
        return Outcome(id: "short threads", lines: 2000, wrong: 2000 - right.count)
    }

    /// Calls that make little sense, and a wide row.
    private static func misuse() -> Outcome {
        let texts = (0..<2000).map { Value.text(Array("\($0)".utf8)) }
        let record = Records.record(of: texts)!
        let checks = [
            Records.integer(in: []) == nil,
            Records.record(of: []) == nil,
            Records.row(of: []) == nil,
            Records.row(of: record, wanted: -1) == [],
            Records.row(of: record) == texts,
        ]
        return Outcome(id: "odd calls and a wide row", lines: checks.count, wrong: checks.count { !$0 })
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var count = 0
        func add() { lock.withLock { count += 1 } }
    }

    private static func parse(_ text: Substring) -> Value {
        let rest = text.dropFirst()
        switch text.first! {
        case "n": return .null
        case "i": return .integer(Int64(rest)!)
        case "r": return .real(Double(bitPattern: UInt64(rest, radix: 16)!))
        case "t": return .text(unhex(rest))
        default: return .blob(unhex(rest))
        }
    }

    private static func print(_ value: Value) -> String {
        switch value {
        case .null: return "n"
        case .integer(let number): return "i\(number)"
        case .real(let number):
            let digits = String(number.bitPattern, radix: 16)
            return "r" + String(repeating: "0", count: 16 - digits.count) + digits
        case .text(let bytes): return "t" + hex(bytes)
        case .blob(let bytes): return "b" + hex(bytes)
        }
    }

    private static func digit(_ letter: UInt8) -> UInt8 { letter <= 57 ? letter - 48 : letter - 87 }

    private static func unhex(_ text: Substring) -> [UInt8] {
        let digits = Array(text.utf8)
        return (0..<digits.count / 2).map { digit(digits[2 * $0]) * 16 + digit(digits[2 * $0 + 1]) }
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: bytes.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }
}
