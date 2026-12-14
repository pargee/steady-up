import SwiftData
import SwiftUI

/// Roll back to a known-good state.
///
/// Framed around the actual failure: not a lost phone, but a number you typed wrong that the
/// progression engine then built on. Every snapshot is labelled with the workout it followed, so
/// picking one is "back to before Thursday", not "back to file 7".
struct BackupsView: View {
    @Environment(\.modelContext) private var context

    @State private var snapshots: [BackupService.StoredSnapshot] = []
    @State private var pendingRestore: BackupService.StoredSnapshot?
    @State private var shareURL: URL?
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.gutter) {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader("Snapshots")

                        Text("Steady Up saves a snapshot of your history after every workout. If a bad number gets in — and the engine starts building on it — you can go back to how things were.")
                            .font(Theme.rounded(12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        Button {
                            BackupService.snapshot(reason: "Manual", context: context)
                            Haptics.logged()
                            reload()
                        } label: {
                            Label("Snapshot now", systemImage: "camera.aperture")
                        }
                        .buttonStyle(ProminentButtonStyle())
                        .accessibilityIdentifier("snapshot-now")
                    }
                }

                if snapshots.isEmpty {
                    Card {
                        Text("No snapshots yet — finish a workout and one is taken for you.")
                            .font(Theme.rounded(12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Card {
                        VStack(spacing: 0) {
                            ForEach(Array(snapshots.enumerated()), id: \.element.id) { index, snapshot in
                                SnapshotRow(
                                    snapshot: snapshot,
                                    onRestore: { pendingRestore = snapshot },
                                    onShare: { shareURL = snapshot.url }
                                )
                                if index < snapshots.count - 1 {
                                    Divider().overlay(Theme.hairline)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 32)
        }
        .background(Theme.background)
        .navigationTitle("Backups")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .sheet(item: $shareURL) { url in
            ShareSheet(items: [url])
        }
        .confirmationDialog(
            pendingRestore.map { "Restore \($0.createdAt.formatted(.dateTime.month().day().hour().minute()))?" } ?? "",
            isPresented: .constant(pendingRestore != nil),
            titleVisibility: .visible
        ) {
            Button("Restore", role: .destructive) {
                if let pendingRestore { restore(pendingRestore) }
                pendingRestore = nil
            }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: {
            Text("Your current history is replaced by this snapshot's \(pendingRestore?.sessionCount ?? 0) workouts. A snapshot of right now is taken first, so this is undoable.")
        }
        .alert("Restore", isPresented: .constant(message != nil)) {
            Button("OK") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func reload() {
        snapshots = BackupService.list()
    }

    private func restore(_ snapshot: BackupService.StoredSnapshot) {
        do {
            let result = try BackupService.restore(from: snapshot.url, context: context)
            var text = "Restored \(result.sessions) workouts and \(result.sets) sets."
            if result.orphanedSets > 0 {
                // Never swallowed: a silent partial restore is worse than a loud one.
                text += " \(result.orphanedSets) sets referenced exercises that are no longer in your library and were skipped."
            }
            message = text
            Haptics.success()
        } catch {
            message = error.localizedDescription
        }
        reload()
    }
}

private struct SnapshotRow: View {
    let snapshot: BackupService.StoredSnapshot
    let onRestore: () -> Void
    let onShare: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot.createdAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                    .font(Theme.rounded(14, weight: .semibold))
                Text("\(snapshot.reason) · \(snapshot.sessionCount) workouts · \(snapshot.setCount) sets")
                    .font(Theme.rounded(11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Button(action: onShare) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(8)
            }
            .buttonStyle(.plain)

            Button("Restore", action: onRestore)
                .font(Theme.rounded(12, weight: .bold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Theme.well, in: .capsule)
                .buttonStyle(.plain)
                .accessibilityIdentifier("restore-snapshot")
        }
        .padding(.vertical, 10)
    }
}

/// So a bare URL can drive `.sheet(item:)`.
extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
