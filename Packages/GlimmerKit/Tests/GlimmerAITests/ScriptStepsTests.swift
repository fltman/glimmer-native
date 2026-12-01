import Foundation
import Testing
@testable import GlimmerAI

/// The steps the GUI and API scripts send (scripts/test-*.sh) are held to the same checks the API makes before it runs
/// anything: a known operation, no parameter it doesn't have, and every number in its range. Those scripts run a test
/// copy and are not part of the gate, so when the range check came (5559ea7) the coverage run's time-limit check went
/// on asking for a blur of radius 250, was refused before it ran, and failed unseen for days (found 2026-12-01).
///
/// A step meant to be refused is left out: one whose line, or the two after it, says "refused" or "unknown", expects a 4xx
/// answer, or names what can't exist (`no_such_op`, a parameter `zz…`). "A step that fails" is kept: it must get past
/// these checks to fail where it says it does (two cases of the language walk, 2026-12-01, sent `font` and `layer`,
/// were refused for the name instead, and so no longer reached the missing font and the missing layer they were for).
/// A step built from shell arithmetic (`$((…))`) or a variable in place of a value isn't JSON, and is left out too.
@Suite struct ScriptStepsTests {
    static let scripts = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("scripts")

    struct Found { let file: String; let line: Int; let json: [String: Any] }

    /// Every `{"op": …}` object in the scripts that parses as JSON, with the line it is on, unless it is meant to be refused.
    static func steps() throws -> (kept: [Found], refused: Int, notJSON: Int) {
        var kept: [Found] = [], refused = 0, notJSON = 0
        let files = try FileManager.default.contentsOfDirectory(atPath: scripts.path).filter { $0.hasSuffix(".sh") }.sorted()
        for file in files {
            let lines = try String(contentsOf: scripts.appendingPathComponent(file), encoding: .utf8)
                .components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\\\"", with: "\"") }
            for (n, line) in lines.enumerated() {
                let window = lines[n..<min(lines.count, n + 3)].joined(separator: "\n")
                let meantToBeRefused = window.range(of: #"refus|unknown|malformed|CODE == 4\d\d|"code"|\(4\d\d\)|no_such_op|"zz"#, options: .regularExpression) != nil
                for object in objects(in: line) {
                    guard let data = object.data(using: .utf8),
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], json["op"] is String else {
                        notJSON += 1; continue
                    }
                    if meantToBeRefused { refused += 1 } else { kept.append(Found(file: file, line: n + 1, json: json)) }
                }
            }
        }
        return (kept, refused, notJSON)
    }

    /// The balanced `{…}` text of each object that starts with `{"op"`, strings respected.
    static func objects(in line: String) -> [String] {
        let chars = Array(line)
        var found: [String] = []
        var i = 0
        while i < chars.count {
            guard chars[i] == "{", String(chars[i..<min(chars.count, i + 5)]) == "{\"op\"" else { i += 1; continue }
            var depth = 0, inString = false, j = i
            while j < chars.count {
                let c = chars[j]
                if inString {
                    if c == "\\" { j += 1 } else if c == "\"" { inString = false }
                } else if c == "\"" { inString = true } else if c == "{" { depth += 1 } else if c == "}" {
                    depth -= 1
                    if depth == 0 { break }
                }
                j += 1
            }
            guard j < chars.count else { break }
            found.append(String(chars[i...j]))
            i = j + 1
        }
        return found
    }

    @Test func theScriptsSendStepsTheAPIAccepts() throws {
        let (kept, refused, notJSON) = try Self.steps()
        // Enough read that a change in how the scripts are written can't leave this checking nothing.
        #expect(kept.count >= 60, "only \(kept.count) steps read from scripts/ (\(refused) meant to be refused, \(notJSON) not JSON)")
        #expect(refused >= 5)
        for step in kept {
            let op = step.json["op"] as! String
            let at = "\(step.file):\(step.line) \(op)"
            guard AgentPlanner.op(named: op) != nil else { Issue.record("\(at): no such operation"); continue }
            var body = step.json
            if body["params"] == nil { body["params"] = [String: Any]() }
            guard let data = try? JSONSerialization.data(withJSONObject: body),
                  let decoded = try? JSONDecoder().decode(AgentStep.self, from: data) else {
                Issue.record("\(at): \"params\" isn't an object"); continue
            }
            if let stray = StepParameters.stray(in: decoded) { Issue.record("\(at): \(stray.message)") }
            if let problem = CanvasSteps.malformed(decoded) { Issue.record("\(at): \(problem)") }
            if let problem = StepParameters.outOfRange(in: decoded) { Issue.record("\(at): \(problem)") }
        }
    }

    /// The check catches what it was made for: the blur the coverage run used to ask for.
    @Test func aStepOutOfItsRangeIsCaught() throws {
        let line = #"BLUR='{"op":"apply_filter","params":{"type":"gaussian_blur","params":{"radius":250}}}'"#
        let object = try #require(Self.objects(in: line).first)
        let data = try #require(object.data(using: .utf8))
        let step = try JSONDecoder().decode(AgentStep.self, from: data)
        #expect(StepParameters.outOfRange(in: step)?.contains("radius must be 0…100") == true)
        #expect(Self.objects(in: #"steps '{"op":"deselect"},{"op":"select_all"}'"#).count == 2)
    }
}
