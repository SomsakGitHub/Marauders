//
//  ReportSheet.swift
//  Marauders
//

import SwiftUI

/// The sheet that reports a clip, a comment or a person: the viewer picks one of seven reasons, may write a note and, when
/// the target has an owner account, may block that account in the same request. It shows what `ReportViewModel` says and
/// decides nothing: Send is one request, and a request that failed leaves the sheet as it was, to try again.
struct ReportSheet: View {
    /// Kept for the sheet's whole life: the closure that presents the sheet runs again whenever the screen under it
    /// updates, and a new model would have forgotten the reason, the note and the request in flight.
    @State private var viewModel: ReportViewModel
    /// Closes the sheet and tells the screen nothing: the Cancel button, and an answer that came for a viewer who is gone.
    let onCancel: () -> Void
    /// Called once, when the Worker has taken the report or what it was about turned out to be gone already.
    let onFinished: (ModerationOutcome) -> Void

    init(
        viewModel: ReportViewModel,
        onCancel: @escaping () -> Void,
        onFinished: @escaping (ModerationOutcome) -> Void
    ) {
        _viewModel = State(initialValue: viewModel)
        self.onCancel = onCancel
        self.onFinished = onFinished
    }

    var body: some View {
        NavigationStack {
            Form {
                if let message = failureMessage {
                    Section {
                        Text(message)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("report.error")
                    }
                }
                Section {
                    ForEach(ReportReason.allCases) { reason in
                        reasonRow(reason)
                    }
                }
                Section {
                    TextField("Add details (optional)", text: $viewModel.note, axis: .vertical)
                        .lineLimit(3...6)
                        .accessibilityIdentifier("report.note")
                } footer: {
                    counter
                }
                if viewModel.offersBlock, let handle = viewModel.route.ownerHandle {
                    Section {
                        Toggle("Also block \(handle)", isOn: $viewModel.alsoBlock)
                            .tint(Color.brandGold)
                            .accessibilityIdentifier("report.alsoBlock")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                        .disabled(isSending)
                        .accessibilityIdentifier("report.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSending {
                        ProgressView()
                            .accessibilityIdentifier("report.sending")
                    } else {
                        Button {
                            Task { await viewModel.send() }
                        } label: {
                            if failureMessage == nil { Text("Send") } else { Text("Try Again") }
                        }
                        .disabled(!viewModel.canSend)
                        .accessibilityIdentifier("report.send")
                    }
                }
            }
        }
        // A request that is out is not abandoned by a swipe, and Cancel waits for it too.
        .interactiveDismissDisabled(isSending)
        .accessibilityIdentifier("report.sheet")
        .onChange(of: viewModel.phase) { _, phase in
            switch phase {
            case .finished(let outcome):
                onFinished(outcome)
            case .discarded:
                // The answer is the viewer before's: the sheet goes, and its screen hears nothing of it.
                onCancel()
            case .editing, .sending, .failed:
                break
            }
        }
        .onChange(of: failureMessage) { _, message in
            // Focus stays where it was, so VoiceOver would otherwise never mention a failed report.
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    private var isSending: Bool { viewModel.phase == .sending }

    /// The words of a failed request; nil in every other phase.
    private var failureMessage: String? {
        if case .failed(let message) = viewModel.phase { return message }
        return nil
    }

    /// One reason: a row that picks it. The chosen one has a checkmark and says so to VoiceOver.
    private func reasonRow(_ reason: ReportReason) -> some View {
        let isChosen = viewModel.reason == reason
        return Button {
            viewModel.reason = reason
        } label: {
            HStack {
                reason.title
                    // `Color.primary`, not the hierarchical `.primary`: inside a Button that one follows the tint and
                    // would draw the seven reasons blue, like links.
                    .foregroundStyle(Color.primary)
                Spacer()
                if isChosen {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("report.reason.\(reason.rawValue)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// How much of the note's 300 characters is left, counted the way the Worker counts them.
    private var counter: some View {
        let remaining = ModerationRules.noteLimit - viewModel.noteCount
        return Group {
            if viewModel.isOverLimit {
                Text("Characters over the limit: \(-remaining)")
            } else {
                Text("Characters left: \(remaining)")
            }
        }
        .monospacedDigit()
        .foregroundStyle(viewModel.isOverLimit ? Color.red : Color.secondary)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityIdentifier("report.counter")
    }
}

extension ReportReason {
    /// What the sheet lists, in the viewer's language.
    fileprivate var title: Text {
        switch self {
        case .spam: Text("Spam")
        case .harassment: Text("Harassment or bullying")
        case .sexual: Text("Nudity or sexual content")
        case .violence: Text("Violence or dangerous acts")
        case .hate: Text("Hate")
        case .privateInfo: Text("Shares private information")
        case .other: Text("Something else")
        }
    }
}
