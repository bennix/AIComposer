import SwiftUI

struct AIBackgroundTaskMenu: View {
    @Bindable var session: EditorSession
    @State private var isOpen = false
    private var running: Int { session.aiBackgroundJobs.filter { $0.state == .running }.count }

    var body: some View {
        if !session.aiBackgroundJobs.isEmpty {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 4) {
                    if running > 0 { ProgressView().controlSize(.mini) }
                    Image(systemName: "sparkles")
                    Text("\(session.aiBackgroundJobs.count)").monospacedDigit()
                }
            }
            .buttonStyle(.borderless)
            .help(L10n.t("Background AI tasks"))
            .accessibilityLabel(L10n.t("Background AI tasks"))
            .accessibilityIdentifier("aiBackgroundTasks")
            .popover(isPresented: $isOpen, arrowEdge: .leading) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.t("Background AI tasks")).font(.headline)
                    Text(L10n.t("Keep editing layers and selections while AI runs.")).font(.caption).foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(session.aiBackgroundJobs) { job in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        if job.state == .running { ProgressView().controlSize(.small) }
                                        Text(job.title).font(.callout.weight(.medium))
                                        Spacer()
                                        Button { session.dismissAIBackgroundJob(job.id) } label: {
                                            Image(systemName: "xmark")
                                        }.buttonStyle(.borderless)
                                            .help(L10n.t(job.state == .running ? "Cancel task" : "Dismiss task"))
                                    }
                                    Text(job.sourceName).font(.caption).foregroundStyle(.secondary)
                                    if let message = job.message { Text(message).font(.caption).foregroundStyle(.orange).textSelection(.enabled) }
                                    if job.state == .ready {
                                        Text(L10n.t("Result ready. Your current edits were preserved.")).font(.caption).foregroundStyle(.secondary)
                                        Button(L10n.t("Apply Result")) { session.applyAIBackgroundJob(job.id) }
                                            .disabled(!session.canApplyAIBackgroundJob(job.id))
                                        if !session.canApplyAIBackgroundJob(job.id) {
                                            Text(L10n.t("Finish the current edit and return to the original canvas to apply.")).font(.caption).foregroundStyle(.secondary)
                                        }
                                    } else if job.state == .completed {
                                        Text(L10n.t("Completed")).font(.caption).foregroundStyle(.secondary)
                                    } else if job.state == .cancelled {
                                        Text(L10n.t("Cancelled")).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Divider()
                            }
                        }
                    }.frame(maxHeight: 340)
                }.padding(16).frame(width: 340)
            }
        }
    }
}
