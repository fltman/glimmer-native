import Foundation
import Testing

/// "Betalt kräver alltid en fråga" (the-apps/SIBLINGS.md, 2026-11-19): every way the window can start a
/// paid picture job asks the person first. The app's code is read, as the other source checks do:
/// - the one place jobs start (`AIController.run`) asks for a paid job unless the person just said yes
///   or the agent API sent its own word;
/// - every function that makes a picture model starts its work through `run(paid: …)` and nowhere else,
///   and none of them skips the question (`asks: false` is only for the text requests Anders left out);
/// - a plan with a paid step never runs by itself, and its Run asks;
/// - no setting runs paid plans without asking.
@Suite struct PaidQuestionTests {
    static let app = SiteExportTests.repo.appending(path: "App")

    static func source(_ name: String) throws -> String { try String(contentsOf: app.appending(path: name), encoding: .utf8) }

    static func allSources() throws -> [(name: String, text: String)] {
        try FileManager.default.contentsOfDirectory(atPath: app.path).filter { $0.hasSuffix(".swift") }.sorted()
            .map { ($0, try source($0)) }
    }

    /// The bodies of the functions in `text` (four-space indented `func`, up to its closing brace at that indent).
    static func functions(_ text: String) -> [(name: String, body: Substring)] {
        text.components(separatedBy: "\n    func ").dropFirst().map { chunk in
            let name = String(chunk.prefix { $0 != "(" && $0 != "<" })
            let end = chunk.range(of: "\n    }")?.lowerBound ?? chunk.endIndex
            return (name, chunk[..<end])
        }
    }

    @Test func theOnePlaceJobsStartAsksForAPaidOne() throws {
        let controller = try Self.source("AIController.swift")
        let run = try #require(Self.functions(controller).first { $0.name == "run" && $0.body.contains("paid: Bool") })
        #expect(run.body.contains("if paid, asks ?? true, mustAskBeforePaid"), "AIController.run starts a paid job without asking")
        #expect(run.body.contains("paidQuestion = PaidQuestion("))
        let gate = try Self.source("PaidQuestion.swift")
        #expect(gate.contains("var mustAskBeforePaid: Bool { !Self.paidJobAgreed && !runningAPISteps && !agentAllowsUnknownPrice }"))
        #expect(try Self.source("DocumentView.swift").contains("PaidQuestionSheet(question:"), "the window shows the question")
    }

    @Test func everyPictureJobStartsThroughTheQuestion() throws {
        var checked = 0
        for (name, text) in try Self.allSources() {
            for f in Self.functions(text) where f.body.contains("try imageModel()") || f.body.contains("? try imageModel()") {
                checked += 1
                #expect(f.body.contains("run(paid: "), "\(name): \(f.name) makes a picture model but doesn't start its work through run(paid:)")
                #expect(!f.body.contains("asks: false"), "\(name): \(f.name) skips the question for a paid picture job")
            }
            // `asks: false` is only for a paid text request (Find Distractions), by Anders's decision of 2026-11-25.
            for line in text.split(separator: "\n") where line.contains("asks: false") && !line.contains("///") {
                #expect(line.contains("\"Find distractions\""), "\(name): a paid job that doesn't ask: \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(checked >= 8, "the check found the picture jobs (generate, edit, fill, expand, relight, reflections, harmonize, upscale): \(checked)")
    }

    @Test func aPlanWithAPaidStepNeverRunsByItselfAndItsRunAsks() throws {
        let agent = try Self.source("AIController+Agent.swift")
        for line in agent.split(separator: "\n") where line.contains("runPlan(") && !line.contains("func runPlan") && !line.contains("//") {
            #expect(line.contains("!plan.usesAI"), "a plan is run by itself without excluding paid plans: \(line.trimmingCharacters(in: .whitespaces))")
        }
        let runPlan = try #require(Self.functions(agent).first { $0.name == "runPlan" })
        #expect(runPlan.body.contains("if plan.usesAI, mustAskBeforePaid"), "Run on a paid plan doesn't ask")
        #expect(runPlan.body.contains("paidQuestion = PaidQuestion("))
        for (name, text) in try Self.allSources() {
            #expect(!text.contains("autoRunAIPlans") && !text.contains("ai.autoRunPlans"), "\(name): a setting that runs paid plans without asking")
        }
    }
}
