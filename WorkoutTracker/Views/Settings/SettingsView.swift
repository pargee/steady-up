import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Query private var sessions: [WorkoutSession]

    @State private var exportURLs: [URL] = []
    @State private var showingShare = false
    @State private var exportError: String?

    private var completed: [WorkoutSession] { sessions.filter { !$0.isDeleted && $0.isComplete } }
    private var setCount: Int { completed.reduce(0) { $0 + $1.completedSetCount } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.gutter) {
                    WorkoutDaysCard()
                    NotificationsCard()
                    HealthCard()
                    exportCard
                    backupsCard
                    aboutCard
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 32)
            }
            .background(Theme.background)
            .navigationTitle("Settings")
            .sheet(isPresented: $showingShare) {
                ShareSheet(items: exportURLs)
            }
            .alert("Export failed", isPresented: .constant(exportError != nil)) {
                Button("OK") { exportError = nil }
            } message: {
                Text(exportError ?? "")
            }
        }
    }

    private var exportCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Export")

                Text("One row per set — weight, reps, tempo, difficulty, and whether the tempo held. Open in a spreadsheet or your favorite analysis tool to inspect your training.")
                    .font(Theme.rounded(12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("\(completed.count) sessions · \(setCount) sets")
                    .font(Theme.rounded(12, weight: .bold))
                    .foregroundStyle(.secondary)

                Button {
                    export()
                } label: {
                    Label("Export CSV & JSON", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(ProminentButtonStyle())
                .disabled(completed.isEmpty)
                .opacity(completed.isEmpty ? 0.5 : 1)
                .accessibilityIdentifier("exportButton")

                if completed.isEmpty {
                    Text("Nothing to export yet — finish a workout first.")
                        .font(Theme.rounded(11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var backupsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Backups")

                Text("A snapshot is saved after every workout. If a wrong number gets in and the engine starts building on it, roll back.")
                    .font(Theme.rounded(12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                NavigationLink {
                    BackupsView()
                } label: {
                    HStack {
                        Label("Snapshots", systemImage: "clock.arrow.circlepath")
                        Spacer()
                        Text("\(BackupService.list().count)")
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                    .font(Theme.rounded(14, weight: .semibold))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("backups-link")
            }
        }
    }

    private var aboutCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("About")
                LabeledContent("Version", value: Bundle.main.appVersion)
                Divider().overlay(Theme.hairline)
                LabeledContent("Data", value: "On this iPhone only")
            }
            .font(Theme.rounded(13, weight: .medium))
        }
    }

    private func export() {
        do {
            exportURLs = try ExportService.exportFiles(context: context)
            showingShare = true
        } catch {
            exportError = error.localizedDescription
        }
    }
}

/// The system share sheet — Files, AirDrop, Mail, whatever.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension Bundle {
    var appVersion: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }
}
