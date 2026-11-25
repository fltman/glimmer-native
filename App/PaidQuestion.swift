import GlimmerAI
import SwiftUI

/// A paid picture job (or a plan with one) waiting for the person's yes. The series' rule
/// (the-apps/SIBLINGS.md, "Betalt kräver alltid en fråga", 2026-11-19): a paid action from the
/// window never starts without a question showing the price, or that it is not known, the rule and
/// the source, even when the price is known. Text requests are left out by Anders's decision
/// (2026-11-25): they keep the first-use notice and the once-per-service tick.
struct PaidQuestion: Identifiable {
    let id = UUID()
    /// What is about to run: the job's title, or the request a plan answers.
    let what: String
    /// For a plan: its paid steps, as the plan shows them.
    var steps: [String] = []
    let start: @MainActor () -> Void
}

struct PaidQuestionSheet: View {
    let question: PaidQuestion
    let done: (Bool) -> Void

    var body: some View {
        let provider = AIController.imageProvider
        VStack(alignment: .leading, spacing: 12) {
            Text("Run “\(question.what)” with \(provider.name)?")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            if !question.steps.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Paid steps in this plan:").font(.callout)
                    ForEach(question.steps, id: \.self) { Text(verbatim: "• \($0)").font(.callout) }
                }
            }
            if PaidPrice.knownInAdvance(service: provider.slug) == false {
                StatusLine(.notice, "Price not known in advance")
                Text("\(provider.name) states no price for a picture job before it runs, so Glimmer can't say what this costs. It is billed to your own key with \(provider.name).")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Glimmer asks before every paid job.")
                .font(.callout).foregroundStyle(.secondary)
            if let prices = provider.pricesURL.flatMap(URL.init(string:)) {
                Link("\(provider.name)'s prices", destination: prices).font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { done(false) }
                    .keyboardShortcut(.cancelAction)
                Button("Run") { done(true) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

extension AIController {
    /// True inside a paid job or plan the person has just said yes to (a task-local value, so a click
    /// elsewhere while a plan runs still asks).
    @TaskLocal static var paidJobAgreed = false

    /// Whether a paid job must ask the person now: from the window, unless they have just said yes.
    /// The agent API carries its own word (`allowPaid`, `allowUnknownPrice`) and is never asked here.
    var mustAskBeforePaid: Bool { !Self.paidJobAgreed && !runningAPISteps && !agentAllowsUnknownPrice }
}
