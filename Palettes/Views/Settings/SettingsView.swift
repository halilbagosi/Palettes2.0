//
//  SettingsView.swift
//  Palettes
//
//  A header with the user's library, then the iCloud sync toggle, library export,
//  help, legal, and — on its own at the bottom — deleting all data.
//

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appData: AppData
    @EnvironmentObject private var replay: OnboardingReplayCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showDeleteConfirmation = false
    @State private var showExportError = false
    @State private var showCustomize = false
    @State private var showMergeChoice = false
    @State private var showTurnOffConfirmation = false
    @State private var showWhatsNew = false
    @AppStorage(AppIconVersion.storageKey) private var iconStored = ""

    private var iconVersion: AppIconVersion {
        AppIconVersion(rawValue: iconStored) ?? AppIconVersion.current
    }

    private var isSignedInToICloud: Bool {
        #if DEBUG
        if ScreenshotSeed.showsICloudSynced { return true }
        #endif
        return FileManager.default.ubiquityIdentityToken != nil
    }

    private var isSyncOn: Bool {
        #if DEBUG
        if ScreenshotSeed.showsICloudSynced { return true }
        #endif
        return appData.storeMode == .cloud
    }

    /// On: asks merge-or-replace when this device has a library. Off: confirms.
    private var syncBinding: Binding<Bool> {
        Binding(
            get: { isSyncOn },
            set: { on in
                ICloudSync.markPromptAnswered()
                if on {
                    if libraryIsEmpty { appData.setICloudSync(enabled: true) } else { showMergeChoice = true }
                } else {
                    showTurnOffConfirmation = true
                }
            }
        )
    }

    private var syncFooter: String {
        if appData.iCloudStoreUnavailable {
            return "iCloud sync couldn't start, so your library is stored only on this device. Try turning it off and on again."
        }
        guard isSyncOn else {
            return "Your library is stored only on this device."
        }
        guard isSignedInToICloud else {
            return "Sign in to iCloud in the Settings app to sync your library across devices. Until then, it's stored only on this device."
        }
        var text = "Your library syncs privately through your iCloud account to your other devices."
        if let error = appData.lastSyncError {
            text += "\n\nLast sync failed: \(error)"
        } else if let date = appData.lastSyncDate {
            text += "\n\nLast synced \(date.formatted(.relative(presentation: .named)))."
        }
        return text
    }

    private var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(version) (\(build))"
    }

    private var librarySummary: String {
        "\(plural(appData.palettes.count, "palette")) · \(plural(appData.colors.count, "color"))"
    }

    /// What "Delete All Data" removes, counted when there's anything to count.
    private var deleteScope: String {
        guard !libraryIsEmpty else { return "every color, palette, and tag" }
        let palettes = plural(appData.palettes.count, "palette")
        let colors = plural(appData.colors.count, "color")
        return "\(palettes), \(colors), and every tag"
    }

    private var libraryIsEmpty: Bool {
        appData.palettes.isEmpty && appData.colors.isEmpty
    }

    @State private var colorCopyFormat = CopyPreference.colorFormat()
    @State private var paletteCopyFormat = CopyPreference.paletteFormat()

    private var colorCopyBinding: Binding<ColorCopyFormat?> {
        Binding(get: { colorCopyFormat }, set: { colorCopyFormat = $0; CopyPreference.setColorFormat($0) })
    }

    private var paletteCopyBinding: Binding<PaletteCopyFormat?> {
        Binding(get: { paletteCopyFormat }, set: { paletteCopyFormat = $0; CopyPreference.setPaletteFormat($0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    header
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                Section {
                    Toggle(isOn: syncBinding) {
                        SettingsRowLabel(
                            title: "iCloud Sync",
                            systemImage: "icloud.fill",
                            tint: .blue
                        )
                    }

                    if isSyncOn && !isSignedInToICloud {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        } label: {
                            SettingsRowLabel(title: "Open Settings", systemImage: "gear", tint: .gray, accessory: .external)
                        }
                    }
                } header: {
                    Text("Sync")
                } footer: {
                    Text(syncFooter)
                }
                .iCloudMergeChoice(appData: appData, isPresented: $showMergeChoice)
                .alert(ICloudSyncCopy.turnOffTitle, isPresented: $showTurnOffConfirmation) {
                    Button("Turn Off", role: .destructive) {
                        appData.setICloudSync(enabled: false)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(ICloudSyncCopy.turnOffMessage)
                }

                Section {
                    Picker(selection: colorCopyBinding) {
                        Text("Ask next time").tag(ColorCopyFormat?.none)
                        ForEach(ColorCopyFormat.allCases) { Text($0.displayName).tag(ColorCopyFormat?.some($0)) }
                    } label: {
                        SettingsRowLabel(title: "Colors", systemImage: "paintpalette.fill", tint: .pink)
                    }
                    Picker(selection: paletteCopyBinding) {
                        Text("Ask next time").tag(PaletteCopyFormat?.none)
                        ForEach(PaletteCopyFormat.allCases) { Text($0.displayName).tag(PaletteCopyFormat?.some($0)) }
                    } label: {
                        SettingsRowLabel(title: "Palettes", systemImage: "square.grid.2x2.fill", tint: .orange)
                    }
                } header: {
                    Text("Copy")
                } footer: {
                    Text("What the copy button on a color or palette copies.")
                }

                Section {
                    Button {
                        exportLibrary()
                    } label: {
                        SettingsRowLabel(
                            title: "Export Library",
                            subtitle: "Every color, palette, and tag as a JSON file",
                            systemImage: "square.and.arrow.up",
                            tint: .indigo
                        )
                    }
                    .disabled(libraryIsEmpty)
                } header: {
                    Text("Library")
                }

                Section("Help") {
                    Button {
                        replayOnboarding()
                    } label: {
                        SettingsRowLabel(
                            title: "Replay Onboarding",
                            subtitle: "See the welcome tour again",
                            systemImage: "sparkles",
                            tint: .purple
                        )
                    }
                    Button {
                        showWhatsNew = true
                    } label: {
                        SettingsRowLabel(
                            title: "What's New",
                            subtitle: "See what Palettes \(WhatsNew.release) brings",
                            systemImage: "gift.fill",
                            tint: .pink
                        )
                    }
                    Link(destination: AppLinks.supportPage) {
                        SettingsRowLabel(title: "Help & Support", systemImage: "questionmark.circle.fill", tint: .teal, accessory: .external)
                    }
                    Link(destination: AppLinks.supportEmailURL) {
                        SettingsRowLabel(title: "Contact Support", systemImage: "envelope.fill", tint: .green, accessory: .external)
                    }
                    Link(destination: AppLinks.feedbackEmailURL) {
                        SettingsRowLabel(title: "Send Feedback", systemImage: "bubble.left.and.text.bubble.right.fill", tint: .orange, accessory: .external)
                    }
                    // A link, not the in-app prompt: the system may decline to
                    // show that, and a row must always do something.
                    if let reviewURL = AppLinks.writeReviewURL {
                        Link(destination: reviewURL) {
                            SettingsRowLabel(title: "Rate Palettes", systemImage: "star.fill", tint: .yellow, accessory: .external)
                        }
                    }
                }

                Section("Legal") {
                    Link(destination: AppLinks.privacyPolicy) {
                        SettingsRowLabel(title: "Privacy Policy", systemImage: "hand.raised.fill", tint: .blue, accessory: .external)
                    }
                    Link(destination: AppLinks.termsOfUse) {
                        SettingsRowLabel(title: "Terms of Use", systemImage: "doc.text.fill", tint: .gray, accessory: .external)
                    }
                }

                // On its own, last, and away from Export: the one action here
                // that can't be undone.
                Section {
                    Button(role: .destructive) {
                        showDeleteConfirmation = true
                    } label: {
                        Text("Delete All Data")
                            .frame(maxWidth: .infinity)
                    }
                    .confirmationDialog("Delete all data?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
                        Button("Delete All Data", role: .destructive) { deleteAll() }
                    } message: {
                        Text("This permanently deletes \(deleteScope), your recent searches, and Siri and Spotlight suggestions. If iCloud sync is on, they're also removed from your other devices. This can't be undone.")
                    }
                } footer: {
                    Text("Permanently removes your library from this device and iCloud.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .softScrollEdge()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showWhatsNew, onDismiss: { WhatsNew.markSeen() }) {
                WhatsNewView { showWhatsNew = false }
                    .presentationDetents([.large])
            }
            .sheet(isPresented: $showCustomize) {
                CustomizeAppearanceView()
                    .presentationDetents([.large])
            }
            .alert("Couldn't export your library.", isPresented: $showExportError) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 10) {
            AppIconPreview(version: iconVersion, size: 88, resolvesAuto: true)
                .shadow(color: .black.opacity(0.12), radius: 12, y: 6)

            VStack(spacing: 2) {
                Text("Palettes")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                Text(librarySummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Version \(versionString)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Button("Customize") {
                showCustomize = true
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private func plural(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    private func exportLibrary() {
        do {
            let data = try appData.libraryExport().jsonData()
            let url = try ExportFiles.write(data, baseName: "palettes-library", ext: "json")
            ShareSheetPresenter.present(items: [url], cleanup: url)
        } catch {
            showExportError = true
        }
    }

    private func replayOnboarding() {
        // The presenter restarts onboarding in the sheet's onDismiss.
        replay.request()
        dismiss()
    }

    private func deleteAll() {
        if appData.deleteAllLibraryData() {
            dismiss()
            ToastManager.shared.show("All data deleted", icon: "trash.fill")
        }
    }
}

/// A Settings row: a tinted icon tile, a title with an optional subtitle and,
/// for links that leave the app, an outbound arrow. Reads in the primary
/// color (not the accent tint buttons and links would otherwise get).
private struct SettingsRowLabel: View {
    enum Accessory {
        case none
        case external
    }

    let title: String
    var subtitle: String? = nil
    let systemImage: String
    let tint: Color
    var accessory: Accessory = .none

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(Color.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
            }

            Spacer(minLength: 0)

            if accessory == .external {
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .opacity(isEnabled ? 1 : 0.45)
    }
}

#Preview {
    SettingsView()
        .environmentObject(AppData(inMemory: true))
        .environmentObject(OnboardingReplayCoordinator())
}
