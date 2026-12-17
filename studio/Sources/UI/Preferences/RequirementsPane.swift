import AppKit
import SwiftUI

/// Requirements: what a first build needs (`RequirementsSummary`), then the engine's whole setup check (`aethernx doctor`),
/// optional checks included and the developers' tools behind a disclosure, with Install Everything Missing, what the last install
/// left missing, and why the check could not run.
struct PreferencesRequirementsPane: View {
    @Environment(AppModel.self) private var model
    @State private var showsDeveloperTools = false

    private static let developerGroup = "Developer tools"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                RequirementsSummary()
                if let check = model.installCheck {
                    installCheck(check)
                }
                report
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            model.refreshPrerequisites()
            // With no report yet, RequirementsSummary runs the check itself; otherwise it is run again, for a report from now
            if model.engine != nil, model.setupReport != nil { model.runSetupCheck() }
        }
    }

    // MARK: The engine's check

    @ViewBuilder
    private var report: some View {
        if let report = model.setupReport {
            let groups = Self.groups(report)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Setup Check")
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(report.ok ? "Everything a build needs is in place." : "Some things a build needs are missing.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if Self.installable(report) {
                    Button("Install Everything Missing") { model.installMissing(report) }
                        .disabled(!model.canStartJob)
                        .help("Installs with Homebrew and the AetherNX tools what the builds need and is missing, then checks again")
                }
            }
            ForEach(groups.filter { $0 != Self.developerGroup }, id: \.self) { group in
                GroupBox {
                    checks(report.checks.filter { $0.group == group })
                } label: {
                    Text(verbatim: group)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            if groups.contains(Self.developerGroup) {
                DisclosureGroup(isExpanded: $showsDeveloperTools) {
                    GroupBox {
                        checks(report.checks.filter { $0.group == Self.developerGroup })
                    }
                    .padding(.top, 6)
                } label: {
                    Text("Developer tools: only for the decompilation work, not for playing")
                }
            }
        } else if model.engine == nil {
            PreferenceNote(.info, "The full setup check comes with the engine: download it, or choose the folder you already have.")
        } else if let error = model.setupError, !model.isCheckingSetup {
            PreferenceNote(.problem, verbatim: Redaction.redact(error))
        } else {
            PreferenceNote(.working, "Checking…")
        }
    }

    private func checks(_ checks: [SetupReport.Check]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(checks.enumerated()), id: \.element.id) { index, check in
                if index > 0 { Divider() }
                PreferencesCheckRow(check: check)
                    .padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 4)
    }

    /// The groups in the order the report gives them.
    private static func groups(_ report: SetupReport) -> [String] {
        var seen: [String] = []
        for check in report.checks where !seen.contains(check.group) { seen.append(check.group) }
        return seen
    }

    /// Whether Install Everything Missing has something to install (AppModel.installMissing: the required checks, and three optional ones).
    private static func installable(_ report: SetupReport) -> Bool {
        report.checks.contains { check in
            let install = check.install ?? ""
            return !check.ok && !install.isEmpty && !install.hasPrefix("open:")
                && (check.required || ["afcclient", "xcodegen", "ios-sdk"].contains(check.key ?? ""))
        }
    }

    // MARK: The last install

    @ViewBuilder
    private func installCheck(_ check: InstallCheck) -> some View {
        let names = check.names.formatted(.list(type: .and))
        if check.stillMissing.isEmpty {
            PreferenceNote(.ok, text: Text("Checked again after the install, and in place: \(names)"))
        } else {
            let missing = check.stillMissing.formatted(.list(type: .and))
            VStack(alignment: .leading, spacing: 4) {
                switch check.outcome {
                case .stopped:
                    PreferenceNote(.warning, text: Text("The install was stopped. Checked again, still missing: \(missing)"))
                case .failed:
                    PreferenceNote(.warning, text: Text("The install ended with an error. Checked again, still missing: \(missing)"))
                case .finished:
                    PreferenceNote(.warning, text: Text("Checked again after the install, still missing: \(missing)"))
                }
                Text("What the install wrote is in Activity, in the main window.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// One check of the report: found, missing or optional (by symbol and in words), what it is for, how to fix it, and the button
/// that installs it when it can be installed from here.
private struct PreferencesCheckRow: View {
    let check: SetupReport.Check
    @Environment(AppModel.self) private var model

    private var why: String? {
        CheckGuide.why(check.key) ?? check.why.flatMap { $0.isEmpty ? nil : $0 }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: check.ok ? "checkmark.circle.fill" : check.required ? "xmark.circle.fill" : "minus.circle")
                .foregroundStyle(check.ok ? AnyShapeStyle(.green) : check.required ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .accessibilityLabel(check.ok ? Text("Found") : check.required ? Text("Missing") : Text("Optional, not found"))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: check.name)
                    if !check.ok, !check.required {
                        Text("Not required")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if !check.ok, let install = check.install, let title = CheckGuide.actionTitle(install) {
                        Button(title) { model.installPrerequisite(check) }
                            .controlSize(.small)
                            .disabled(model.job?.isRunning == true && !install.hasPrefix("open:"))
                    }
                }
                if !check.ok, let why {
                    Text(verbatim: why)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !check.ok, !check.fix.isEmpty {
                    HStack(spacing: 6) {
                        Text(verbatim: check.fix)
                            .font(.callout.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        PreferenceIconButton(title: "Copy", systemImage: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(check.fix, forType: .string)
                        }
                    }
                } else if check.ok, !check.detail.isEmpty {
                    Text(verbatim: Redaction.redact(check.detail))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }
}
