import SwiftUI
import Combine
import SwiftData
import AppIntents
import CoreData
import UIKit
import os

@MainActor
class AppData: ObservableObject {
    /// Not main-actor isolated: the synthesized isolated deinit crashes on
    /// iOS 17/18 (see CLAUDE.md).
    nonisolated deinit {}

    @Published var activeTab: TabValue = .palettes

    /// Color to pre-select when the Generate tab is opened from a color detail view.
    @Published var pendingGenerateColorID: UUID?

    @Published var colors: [ColorViewModel] = []
    @Published var palettes: [PaletteViewModel] = []

    /// App-wide custom tag library (ordered, deduped), in addition to
    /// `ColorRole.defaults`. Mutate only through `addCustomTag`/
    /// `renameCustomTag`/`deleteCustomTag` so uniqueness invariants hold.
    @Published var customTags: [String] = []

    /// Single app-wide instance shared by the UI and App Intents so both see
    /// (and persist through) the same in-memory library.
    #if DEBUG
    /// In-memory while `ScreenshotSeed` is active, so its demo library never
    /// overwrites the device's real one.
    static let shared = AppData(inMemory: ScreenshotSeed.isActive)
    #else
    static let shared = AppData()
    #endif

    /// Palette id an Open intent asked to show; PaletteView consumes it.
    @Published var pendingOpenPaletteID: UUID?
    /// Color id a widget asked to show; ColorsView consumes it.
    @Published var pendingOpenColorID: UUID?
    /// Search term a Search/Find intent asked to show; SearchView consumes it.
    @Published var pendingSearchTerm: String?

    /// Returns the term a Search intent queued (if any) and clears it.
    func takePendingSearchTerm() -> String? {
        defer { pendingSearchTerm = nil }
        return pendingSearchTerm
    }
    /// Transient (never persisted): the palette that should show the
    /// onboarding coach mark when its detail screen appears.
    @Published var coachMarkPaletteID: UUID?
    /// Transient: set once the coach mark is dismissed, arming the one-time
    /// onboarding extras sheet for that palette.
    @Published var extrasPaletteID: UUID?
    /// Transient: "Start creating" on the extras sheet asked the Palettes
    /// tab to return to its library and show its display and filter options.
    @Published var libraryOptionsTourPending = false
    /// Transient: the extras sheet was closed without "Start creating" (×
    /// or a swipe), so the options card waits for the user to return to the
    /// palette library on their own.
    @Published var libraryOptionsTourOnReturn = false

    private var container: ModelContainer?
    private var cancellables: Set<AnyCancellable> = []

    /// True while the published arrays are being replaced from the store, so
    /// the debounced persistence sinks don't write back what was just read.
    private var isReloading = false
    /// True only while `load()` assigns the arrays, so those assignments
    /// aren't mistaken for edits. Edits made later in the reload window are
    /// still marked dirty and written once it closes.
    private var isApplyingLoad = false
    /// Bumped on every `reloadFromStore()`; lets `waitUntilLoaded` detect a reload.
    private var reloadGeneration = 0

    /// Pending task that clears `isReloading`; cancelled and replaced on each
    /// reload so the flag clears 600 ms after the most recent one.
    private var reloadResetTask: Task<Void, Never>?

    /// True when `colors`/`palettes` have local edits that haven't been
    /// successfully persisted yet (e.g. because a reload was in flight, or
    /// the last save failed). Used to flush before reloads and retry after.
    private var isDirtyColors = false
    private var isDirtyPalettes = false
    private var isDirtyTags = false

    /// ids the store held as of the most recent load/persist, used to tell
    /// "user deleted this" apart from "this arrived from CloudKit after our
    /// snapshot was taken" when diffing on persist.
    private var lastPersistedColorIDs: Set<UUID> = []
    private var lastPersistedPaletteIDs: Set<UUID> = []

    /// Source photos (JPEG) waiting to be written onto their palette's record:
    /// a palette saved moments ago may not have a record yet (the write-back
    /// is debounced), and a store switch carries photos across this way.
    private var pendingSourceImages: [UUID: Data] = [:]

    /// Lowercased tag names the store held as of the most recent load/persist
    /// (tags have no published identity beyond their name, since uniqueness
    /// is enforced case-insensitively). Same "user deleted" vs. "fresh
    /// remote" diffing role as the ID sets above.
    private var lastPersistedTagNames: Set<String> = []

    /// False for in-memory (preview/test) instances, and for the test host's
    /// own `shared` instance, so tests never touch (or wait on) the real
    /// Spotlight index.
    private let indexesSpotlight: Bool

    /// Keeps the widgets' copy of the library current. Nil for previews and
    /// tests, so they never touch the real App Group file.
    private let widgetWriter: WidgetSnapshotWriter?

    /// Which store the library is read from and written to. Published so
    /// Settings can show the sync toggle's real state.
    @Published private(set) var storeMode: LibraryStoreMode = .local
    /// True when sync is on but the iCloud store couldn't be opened, so the
    /// library fell back to the local store.
    @Published private(set) var iCloudStoreUnavailable = false
    /// The most recent finished CloudKit export/import, for Settings.
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var lastSyncError: String?

    /// Opens the store for a mode. Swapped out by tests.
    private let storeFactory: (LibraryStoreMode) -> ModelContainer?

    init(inMemory: Bool = false,
         syncEnabled: Bool? = nil,
         storeFactory: ((LibraryStoreMode) -> ModelContainer?)? = nil) {
        indexesSpotlight = !inMemory
            && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        #if DEBUG
        // The screenshot seed runs in memory, but widget screenshots need its
        // library, so it writes the snapshot too (outside tests).
        let writesWidgets = indexesSpotlight
            || (ScreenshotSeed.isActive && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil)
        #else
        let writesWidgets = indexesSpotlight
        #endif
        widgetWriter = writesWidgets ? WidgetSnapshotWriter() : nil
        if let storeFactory {
            self.storeFactory = storeFactory
        } else if inMemory {
            self.storeFactory = { _ in ICloudSync.makeInMemoryContainer() }
        } else {
            self.storeFactory = ICloudSync.makeContainer
        }
        // In-memory instances (previews, tests, screenshots) never sync.
        let wantsCloud = syncEnabled ?? (!inMemory && ICloudSync.isEnabled())
        if wantsCloud, let cloud = self.storeFactory(.cloud) {
            container = cloud
            storeMode = .cloud
        } else {
            // Sync off, or the iCloud store couldn't be opened (entitlement
            // missing, store damaged): run on the local store rather than
            // crashing, and say so in Settings.
            container = self.storeFactory(.local)
            storeMode = .local
            iCloudStoreUnavailable = wantsCloud
        }

        // Obsolete: sample data is no longer seeded.
        UserDefaults.standard.removeObject(forKey: "didSeedSampleData")

        load()
        migrateTitleCaseNamesIfNeeded()

        // Persist whenever the arrays change, debounced so bursts of edits
        // (e.g. saving a generated palette) write once.
        $colors
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] updated in
                guard let self, !self.isReloading else { return }
                Task { @MainActor in self.persistColors(updated) }
            }
            .store(in: &cancellables)

        $palettes
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] updated in
                guard let self, !self.isReloading else { return }
                Task { @MainActor in self.persistPalettes(updated) }
            }
            .store(in: &cancellables)

        $customTags
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] updated in
                guard let self, !self.isReloading else { return }
                Task { @MainActor in self.persistTags(updated) }
            }
            .store(in: &cancellables)

        // Keep Spotlight's copy of the library current so Siri can find it.
        // (No dropFirst() — the initial load should also be indexed.)
        if indexesSpotlight {
            $palettes.combineLatest($colors)
                .debounce(for: .seconds(2), scheduler: RunLoop.main)
                .sink { palettes, colors in
                    // `PaletteEntity.init`/`ColorEntity.init` are @MainActor; the
                    // sink closure itself isn't isolated, so hop explicitly
                    // (matching the persistence sinks above) rather than relying
                    // on RunLoop.main scheduling to satisfy the compiler.
                    Task { @MainActor in
                        if #available(iOS 26.0, *) {
                            EntityIndexer.reindex(
                                palettes: palettes.map(PaletteEntity.init),
                                colors: colors.map(ColorEntity.init)
                            )
                            // Refresh the palette / color values Siri phrases resolve against.
                            PalettesShortcuts.updateAppShortcutParameters()
                        }
                    }
                }
                .store(in: &cancellables)
        }

        // Keep the widgets' snapshot current. No dropFirst(): the initial
        // load is written too.
        if let widgetWriter {
            $palettes.combineLatest($colors)
                .debounce(for: .seconds(1), scheduler: RunLoop.main)
                .sink { palettes, colors in
                    Task { @MainActor in widgetWriter.update(palettes: palettes, colors: colors) }
                }
                .store(in: &cancellables)
        }

        // Mark edits dirty immediately (not debounced) so a reload that
        // lands mid-debounce knows there's unpersisted work to flush/retry.
        $colors
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, !self.isApplyingLoad else { return }
                self.isDirtyColors = true
            }
            .store(in: &cancellables)

        $palettes
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, !self.isApplyingLoad else { return }
                self.isDirtyPalettes = true
            }
            .store(in: &cancellables)

        $customTags
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, !self.isApplyingLoad else { return }
                self.isDirtyTags = true
            }
            .store(in: &cancellables)

        // Reload when CloudKit finishes importing changes from another
        // device, and on foregrounding as a safety net.
        NotificationCenter.default.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification)
            .compactMap { note in
                note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event
            }
            .filter { $0.endDate != nil && $0.type != .setup }
            .receive(on: RunLoop.main)
            .sink { [weak self] event in
                guard let self, self.storeMode == .cloud else { return }
                self.lastSyncDate = event.endDate
                self.lastSyncError = event.error.map(ICloudSync.describe)
                if let error = event.error {
                    // The full error, with its per-record reasons, for Console.
                    ICloudSync.logger.error("CloudKit \(event.type == .import ? "import" : "export", privacy: .public) failed: \(String(describing: error), privacy: .public)")
                }
                if event.type == .import { self.reloadFromStore() }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reloadFromStore() }
            .store(in: &cancellables)

        // Write edits still inside the 300 ms debounce before the app can be
        // suspended or killed.
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.flushPendingChanges() }
            .store(in: &cancellables)
    }

    // MARK: - Load

    /// Refetches the store and replaces the published arrays without
    /// triggering a write-back. The flag outlives the sinks' 300 ms debounce
    /// and clears 600 ms after the most recent reload.
    /// Internal (not private) so tests can drive it.
    func reloadFromStore() {
        guard container != nil else { return }
        reloadGeneration += 1
        // Flush any pending local edits before we replace the in-memory
        // arrays, so a reload can't clobber work that hasn't hit the store.
        if isDirtyColors { persistColors(colors) }
        if isDirtyPalettes { persistPalettes(palettes) }
        if isDirtyTags { persistTags(customTags) }
        isReloading = true
        load()
        reloadResetTask?.cancel()
        reloadResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self.isReloading = false
            // Retry any edit whose debounced persist was guarded out while
            // isReloading was true.
            if self.isDirtyColors { self.persistColors(self.colors) }
            if self.isDirtyPalettes { self.persistPalettes(self.palettes) }
            if self.isDirtyTags { self.persistTags(self.customTags) }
        }
    }

    /// For intent launches into a fresh process. `load()` is synchronous, so
    /// a non-empty store is already usable and this returns immediately. If
    /// the store is empty (fresh install, CloudKit import pending) it waits,
    /// bounded by `timeout`, for the first `reloadFromStore()` and then
    /// returns whether or not data arrived.
    func waitUntilLoaded(timeout: Duration = .seconds(2)) async {
        guard colors.isEmpty, palettes.isEmpty else { return }
        let startGeneration = reloadGeneration
        let deadline = ContinuousClock.now + timeout
        while reloadGeneration == startGeneration, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    static let titleCaseMigrationKey = "didTitleCaseNames.v1"

    /// One-time pass that writes Title Case names back to the store. The view
    /// models title every name as they load (any word not already
    /// capitalized, not just all-lowercase names), so this only persists the
    /// result. The flag is set only once there is
    /// a library to migrate (a fresh install, or a CloudKit import still
    /// pending, tries again next launch).
    func migrateTitleCaseNamesIfNeeded(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: Self.titleCaseMigrationKey) else { return }
        guard !colors.isEmpty || !palettes.isEmpty else { return }
        defaults.set(true, forKey: Self.titleCaseMigrationKey)
        persistColors(colors)
        persistPalettes(palettes)
    }

    private func load() {
        isApplyingLoad = true
        defer { isApplyingLoad = false }
        guard let context = container?.mainContext else {
            colors = []
            palettes = []
            return
        }

        let storedColors = (try? context.fetch(
            FetchDescriptor<StoredColor>(sortBy: [SortDescriptor(\.sortIndex)])
        )) ?? []
        let storedPalettes = (try? context.fetch(
            FetchDescriptor<StoredPalette>(sortBy: [SortDescriptor(\.sortIndex)])
        )) ?? []
        let storedTags = (try? context.fetch(
            FetchDescriptor<StoredTag>(sortBy: [SortDescriptor(\.sortIndex)])
        )) ?? []

        lastPersistedColorIDs = Set(storedColors.map(\.id))
        lastPersistedPaletteIDs = Set(storedPalettes.map(\.id))
        lastPersistedTagNames = Set(storedTags.map { $0.name.lowercased() })

        var seenTagNames = Set<String>()
        customTags = storedTags.filter { seenTagNames.insert($0.name.lowercased()).inserted }.map(\.name)

        var seenColorIDs = Set<UUID>()
        let uniqueColors = storedColors.filter { seenColorIDs.insert($0.id).inserted }
        var seenPaletteIDs = Set<UUID>()
        let uniquePalettes = storedPalettes.filter { seenPaletteIDs.insert($0.id).inserted }

        colors = uniqueColors.map { stored in
            ColorViewModel(
                id: stored.id,
                name: stored.name,
                color: Color(hex: stored.hex) ?? .gray,
                HEX: stored.hex,
                usedInPalette: stored.usedInPalette,
                isFavorite: stored.isFavorite,
                isGenerated: stored.isGenerated,
                sourcePalette: stored.sourcePaletteID.map {
                    GenerationSource(paletteID: $0, paletteName: stored.sourcePaletteName)
                }
            )
        }
        palettes = uniquePalettes.map { stored in
            PaletteViewModel(
                id: stored.id,
                name: stored.name,
                colors: stored.hexCodes.map { Color(hex: $0) ?? .gray },
                hexCodes: stored.hexCodes,
                colorNames: stored.colorNames,
                colorRoles: stored.colorRoles,
                isFavorite: stored.isFavorite,
                isGenerated: stored.isGenerated,
                generationMode: stored.generationMode.isEmpty ? nil : stored.generationMode,
                generationVibe: stored.generationVibe.isEmpty ? nil : stored.generationVibe
            )
        }
    }

    // MARK: - Persist

    /// Upserts by id instead of rewriting the table so CloudKit only syncs
    /// the records that actually changed. Duplicate-id records (which CloudKit
    /// can create when two devices insert before first sync) are deleted on
    /// the next save.
    private func persistColors(_ list: [ColorViewModel]) {
        guard let context = container?.mainContext else { return }
        let existing = (try? context.fetch(FetchDescriptor<StoredColor>())) ?? []
        var byID: [UUID: StoredColor] = [:]
        var duplicates: [StoredColor] = []
        for item in existing {
            if byID[item.id] != nil { duplicates.append(item) } else { byID[item.id] = item }
        }

        for (index, color) in list.enumerated() {
            if let stored = byID.removeValue(forKey: color.id) {
                if stored.name != color.name { stored.name = color.name }
                if stored.hex != color.HEX { stored.hex = color.HEX }
                if stored.usedInPalette != color.usedInPalette { stored.usedInPalette = color.usedInPalette }
                if stored.isFavorite != color.isFavorite { stored.isFavorite = color.isFavorite }
                if stored.isGenerated != color.isGenerated { stored.isGenerated = color.isGenerated }
                if stored.sortIndex != index { stored.sortIndex = index }
                let sourceID = color.sourcePalette?.paletteID
                let sourceName = color.sourcePalette?.paletteName ?? ""
                if stored.sourcePaletteID != sourceID { stored.sourcePaletteID = sourceID }
                if stored.sourcePaletteName != sourceName { stored.sourcePaletteName = sourceName }
            } else {
                context.insert(StoredColor(
                    id: color.id,
                    name: color.name,
                    hex: color.HEX,
                    usedInPalette: color.usedInPalette,
                    isFavorite: color.isFavorite,
                    isGenerated: color.isGenerated,
                    sortIndex: index,
                    sourcePaletteID: color.sourcePalette?.paletteID,
                    sourcePaletteName: color.sourcePalette?.paletteName ?? ""
                ))
            }
        }
        for duplicate in duplicates { context.delete(duplicate) }

        var sawFreshRemote = false
        var keptFreshRemoteIDs: Set<UUID> = []
        for (id, orphan) in byID {
            if lastPersistedColorIDs.contains(id) {
                context.delete(orphan)          // user-removed: we knew this record
            } else {
                sawFreshRemote = true           // arrived from CloudKit after our snapshot: keep
                keptFreshRemoteIDs.insert(id)
            }
        }

        guard context.hasChanges else {
            isDirtyColors = false
            return
        }
        do {
            try context.save()
            isDirtyColors = false
            lastPersistedColorIDs = Set(list.map(\.id)).union(keptFreshRemoteIDs)
            if sawFreshRemote {
                reloadFromStore()
            }
        } catch {
            ToastManager.shared.show("Couldn't save your changes.", icon: "exclamationmark.triangle.fill")
            // dirty flag stays set so the next edit or reload retries the save
        }
    }

    private func persistPalettes(_ list: [PaletteViewModel]) {
        guard let context = container?.mainContext else { return }
        let existing = (try? context.fetch(FetchDescriptor<StoredPalette>())) ?? []
        var byID: [UUID: StoredPalette] = [:]
        var duplicates: [StoredPalette] = []
        for item in existing {
            if byID[item.id] != nil { duplicates.append(item) } else { byID[item.id] = item }
        }
        // A duplicate about to go hands its photo to the record that stays,
        // if that one has none (a photo may have been written to either).
        for duplicate in duplicates {
            if let kept = byID[duplicate.id], kept.sourceImageData == nil,
               let photo = duplicate.sourceImageData {
                kept.sourceImageData = photo
            }
        }

        for (index, palette) in list.enumerated() {
            if let stored = byID.removeValue(forKey: palette.id) {
                if stored.name != palette.name { stored.name = palette.name }
                if stored.hexCodes != palette.hexCodes { stored.hexCodes = palette.hexCodes }
                if stored.colorNames != palette.colorNames { stored.colorNames = palette.colorNames }
                if stored.colorRoles != palette.colorRoles { stored.colorRoles = palette.colorRoles }
                if stored.isFavorite != palette.isFavorite { stored.isFavorite = palette.isFavorite }
                if stored.isGenerated != palette.isGenerated { stored.isGenerated = palette.isGenerated }
                if stored.sortIndex != index { stored.sortIndex = index }
                let mode = palette.generationMode ?? "", vibe = palette.generationVibe ?? ""
                if stored.generationMode != mode { stored.generationMode = mode }
                if stored.generationVibe != vibe { stored.generationVibe = vibe }
                if let photo = pendingSourceImages[palette.id] { stored.sourceImageData = photo }
            } else {
                let stored = StoredPalette(
                    id: palette.id,
                    name: palette.name,
                    hexCodes: palette.hexCodes,
                    colorNames: palette.colorNames,
                    colorRoles: palette.colorRoles,
                    isFavorite: palette.isFavorite,
                    isGenerated: palette.isGenerated,
                    sortIndex: index,
                    generationMode: palette.generationMode ?? "",
                    generationVibe: palette.generationVibe ?? ""
                )
                stored.sourceImageData = pendingSourceImages[palette.id]
                context.insert(stored)
            }
        }
        for duplicate in duplicates { context.delete(duplicate) }
        let writtenPhotos = Set(pendingSourceImages.keys).intersection(list.map(\.id))

        var sawFreshRemote = false
        var keptFreshRemoteIDs: Set<UUID> = []
        for (id, orphan) in byID {
            if lastPersistedPaletteIDs.contains(id) {
                context.delete(orphan)          // user-removed: we knew this record
            } else {
                sawFreshRemote = true           // arrived from CloudKit after our snapshot: keep
                keptFreshRemoteIDs.insert(id)
            }
        }

        guard context.hasChanges else {
            isDirtyPalettes = false
            return
        }
        do {
            try context.save()
            // Written, or the palette is gone: nothing left to write.
            let listed = Set(list.map(\.id))
            pendingSourceImages = pendingSourceImages.filter { listed.contains($0.key) && !writtenPhotos.contains($0.key) }
            isDirtyPalettes = false
            lastPersistedPaletteIDs = Set(list.map(\.id)).union(keptFreshRemoteIDs)
            if sawFreshRemote {
                reloadFromStore()
            }
        } catch {
            ToastManager.shared.show("Couldn't save your changes.", icon: "exclamationmark.triangle.fill")
            // dirty flag stays set so the next edit or reload retries the save
        }
    }

    /// Upserts by (lowercased) name instead of rewriting the table, mirroring
    /// `persistColors`/`persistPalettes`. Tags have no published identity
    /// beyond their name, so name is the natural upsert key here: uniqueness
    /// is already enforced case-insensitively by `addCustomTag`/
    /// `renameCustomTag`.
    private func persistTags(_ list: [String]) {
        guard let context = container?.mainContext else { return }
        let existing = (try? context.fetch(FetchDescriptor<StoredTag>())) ?? []
        var byName: [String: StoredTag] = [:]
        var duplicates: [StoredTag] = []
        for item in existing {
            let key = item.name.lowercased()
            if byName[key] != nil { duplicates.append(item) } else { byName[key] = item }
        }

        for (index, name) in list.enumerated() {
            let key = name.lowercased()
            if let stored = byName.removeValue(forKey: key) {
                if stored.name != name { stored.name = name }
                if stored.sortIndex != index { stored.sortIndex = index }
            } else {
                context.insert(StoredTag(id: UUID(), name: name, sortIndex: index))
            }
        }
        for duplicate in duplicates { context.delete(duplicate) }

        var sawFreshRemote = false
        var keptFreshRemoteNames: Set<String> = []
        for (key, orphan) in byName {
            if lastPersistedTagNames.contains(key) {
                context.delete(orphan)          // user-removed: we knew this record
            } else {
                sawFreshRemote = true           // arrived from CloudKit after our snapshot: keep
                keptFreshRemoteNames.insert(key)
            }
        }

        guard context.hasChanges else {
            isDirtyTags = false
            return
        }
        do {
            try context.save()
            isDirtyTags = false
            lastPersistedTagNames = Set(list.map { $0.lowercased() }).union(keptFreshRemoteNames)
            if sawFreshRemote {
                reloadFromStore()
            }
        } catch {
            ToastManager.shared.show("Couldn't save your changes.", icon: "exclamationmark.triangle.fill")
            // dirty flag stays set so the next edit or reload retries the save
        }
    }

    #if DEBUG
    /// Test-only seam for directly manipulating the underlying store to
    /// simulate out-of-band changes (e.g. a CloudKit import arriving).
    internal var testContext: ModelContext? { container?.mainContext }
    #endif

    // MARK: - Intent API

    /// Appends a palette and persists it synchronously before returning.
    ///
    /// Intents (Siri/Shortcuts) can have the process suspended immediately
    /// after `perform()` returns, before the normal 300 ms debounced sink
    /// would fire, which would let the "Saved" result lie. Persisting here
    /// directly is safe: `persistPalettes` upserts by id and is a no-op if
    /// the debounced sink later fires and finds nothing changed
    /// (`context.hasChanges` guard).
    @discardableResult
    func addPalette(name: String, paletteColors: [PaletteColor], isGenerated: Bool = false,
                    generationMode: String? = nil, generationVibe: String? = nil) -> PaletteViewModel {
        let palette = PaletteViewModel(name: name, paletteColors: paletteColors, isGenerated: isGenerated,
                                       generationMode: generationMode, generationVibe: generationVibe)
        palettes.append(palette)
        persistPalettes(palettes)
        return palette
    }

    // MARK: - Source photos

    /// The photo a palette was made from, if it was saved with one. Read
    /// from the store on demand; palettes don't carry their photo in memory.
    func sourceImage(forPalette id: UUID) -> UIImage? {
        let data = pendingSourceImages[id] ?? storedPalette(id: id)?.sourceImageData
        return data.flatMap { UIImage(data: $0) }
    }

    /// Saves `image` as the photo a palette was made from, replacing any it
    /// had. Written with the palette's next write-back (or now, when its
    /// record exists), downsized to a 2048 px JPEG.
    func setSourceImage(_ image: UIImage, forPalette id: UUID) {
        guard let data = Self.sourceImageJPEG(image) else { return }
        pendingSourceImages[id] = data
        guard let stored = storedPalette(id: id), let context = container?.mainContext else { return }
        stored.sourceImageData = data
        do {
            try context.save()
            pendingSourceImages[id] = nil
        } catch {
            // Stays pending; the next palette write-back retries it.
        }
    }

    static func sourceImageJPEG(_ image: UIImage) -> Data? {
        image.downsampled(longSide: 2048).jpegData(compressionQuality: 0.85)
    }

    private func storedPalette(id: UUID) -> StoredPalette? {
        guard let context = container?.mainContext else { return nil }
        var descriptor = FetchDescriptor<StoredPalette>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Copies each listed palette's photo from `source` onto its record in the
    /// current store, one record at a time and saved in small batches, so a
    /// library full of photos is never all in memory at once. Palettes in
    /// `skipping` already have a newer photo written. Returns false if a save
    /// fails.
    private func carrySourceImages(of ids: [UUID], skipping: Set<UUID>, from source: ModelContainer) -> Bool {
        guard let context = container?.mainContext else { return false }
        let from = ModelContext(source)
        var unsaved = 0
        for id in ids where !skipping.contains(id) {
            let copied: Bool = autoreleasepool {
                var old = FetchDescriptor<StoredPalette>(predicate: #Predicate { $0.id == id })
                old.fetchLimit = 1
                guard let photo = (try? from.fetch(old))?.first?.sourceImageData,
                      let target = storedPalette(id: id) else { return false }
                target.sourceImageData = photo
                return true
            }
            guard copied else { continue }
            unsaved += 1
            if unsaved >= 8 {
                guard (try? context.save()) != nil else { return false }
                unsaved = 0
            }
        }
        return unsaved == 0 || (try? context.save()) != nil
    }

    /// Adds a palette's colors to the Colors library, skipping any hex already
    /// there (case-insensitive). Shared by Generate and onboarding so the two
    /// save paths can't drift. Does not persist synchronously: the normal
    /// debounced write-back handles it. Generated colors remember `source`,
    /// the palette they were generated as part of.
    func addPaletteColorsToLibrary(_ paletteColors: [PaletteColor], isGenerated: Bool,
                                   source: PaletteViewModel? = nil) {
        for paletteColor in paletteColors {
            let hex = paletteColor.hex
            guard !hex.isEmpty else { continue }
            let alreadyExists = colors.contains { $0.HEX.caseInsensitiveCompare(hex) == .orderedSame }
            guard !alreadyExists else { continue }
            let name = uniqueColorName(preferred: paletteColor.name, forHex: hex)
            colors.append(ColorViewModel(
                name: name,
                color: paletteColor.color,
                HEX: hex,
                usedInPalette: true,
                isGenerated: isGenerated,
                sourcePalette: isGenerated ? source.map {
                    GenerationSource(paletteID: $0.id, paletteName: $0.name)
                } : nil
            ))
        }
    }

    /// Appends a standalone color and persists it synchronously before returning.
    ///
    /// Same headless-intent durability concern as `addPalette`: without a
    /// synchronous persist here, a suspended-after-`perform()` process could
    /// report success without ever writing to the store. `persistColors` is
    /// idempotent (upsert by id), so the later debounced write is harmless.
    @discardableResult
    func addColor(name: String, hex: String) -> ColorViewModel {
        let color = ColorViewModel(
            name: uniqueColorName(preferred: name, forHex: hex),
            color: Color(hex: hex) ?? .gray,
            HEX: hex,
            usedInPalette: false
        )
        colors.append(color)
        persistColors(colors)
        return color
    }

    // MARK: - Data lifecycle

    static let recentSearchesKey = "recentSearches"

    /// Persists any edits still waiting on the debounce. Safe to call any
    /// time: each persist is an idempotent upsert.
    func flushPendingChanges() {
        if isDirtyColors { persistColors(colors) }
        if isDirtyPalettes { persistPalettes(palettes) }
        if isDirtyTags { persistTags(customTags) }
        // Also write the widget snapshot now, in case its 1 s debounce hasn't fired.
        widgetWriter?.update(palettes: palettes, colors: colors)
    }

    /// Deletes every color, palette and custom tag (with CloudKit on, the
    /// deletions sync to the user's other devices), plus recent searches,
    /// Spotlight/Siri entities, and leftover temp exports. Objects are
    /// deleted one by one rather than batch-deleted so
    /// CloudKit mirroring sees each deletion. Returns false (library left as
    /// it was) if the store can't be saved.
    @discardableResult
    func deleteAllLibraryData() -> Bool {
        if let context = container?.mainContext {
            do {
                for item in try context.fetch(FetchDescriptor<StoredColor>()) { context.delete(item) }
                for item in try context.fetch(FetchDescriptor<StoredPalette>()) { context.delete(item) }
                for item in try context.fetch(FetchDescriptor<StoredTag>()) { context.delete(item) }
                try context.save()
            } catch {
                context.rollback()
                ToastManager.shared.show("Couldn't delete your data.", icon: "exclamationmark.triangle.fill")
                return false
            }
        }

        lastPersistedColorIDs = []
        lastPersistedPaletteIDs = []
        lastPersistedTagNames = []
        pendingSourceImages = [:]
        colors = []
        palettes = []
        customTags = []
        // Must be cleared after the `[]` assignments: the dirty-marking sinks fire synchronously on assignment.
        isDirtyColors = false
        isDirtyPalettes = false
        isDirtyTags = false

        UserDefaults.standard.removeObject(forKey: Self.recentSearchesKey)
        ExportFiles.removeAll()
        if indexesSpotlight, #available(iOS 26.0, *) {
            EntityIndexer.removeAll()
        }
        return true
    }

    // MARK: - iCloud sync

    /// Turns iCloud sync on or off by moving the library to the other store.
    ///
    /// - Turning on with `.merge` copies this device's library into the
    ///   iCloud store alongside whatever is already there; with
    ///   `.replaceWithICloud` this device's library is left behind and the
    ///   iCloud store's contents (plus anything still to download) take over.
    /// - Turning off copies the current library into the local store,
    ///   replacing what was there, so nothing disappears from this device.
    ///   Copies already in iCloud stay on the user's other devices.
    ///
    /// Returns false, leaving everything as it was, if the target store can't
    /// be opened or written.
    @discardableResult
    func setICloudSync(enabled: Bool, choice: ICloudSyncMergeChoice = .merge,
                       defaults: UserDefaults = .standard) -> Bool {
        let target: LibraryStoreMode = enabled ? .cloud : .local
        guard target != storeMode else {
            defaults.set(enabled, forKey: ICloudSync.enabledKey)
            if !enabled { iCloudStoreUnavailable = false }
            return true
        }
        flushPendingChanges()
        guard let newContainer = storeFactory(target) else {
            ToastManager.shared.show(enabled ? "Couldn't turn on iCloud sync." : "Couldn't turn off iCloud sync.",
                                     icon: "exclamationmark.icloud.fill")
            return false
        }

        let carried = (colors: colors, palettes: palettes, tags: customTags)
        let previous = (container: container, mode: storeMode)
        reloadResetTask?.cancel()
        isReloading = true
        container = newContainer
        storeMode = target
        load()   // what the target store already holds; resets the persisted-id snapshots

        if enabled {
            if choice == .merge {
                colors = ICloudSync.merge(carried.colors, colors)
                palettes = ICloudSync.merge(carried.palettes, palettes)
                customTags = ICloudSync.mergeTags(carried.tags, customTags)
            }
        } else {
            // The local store becomes an exact copy of the synced library.
            colors = carried.colors
            palettes = carried.palettes
            customTags = carried.tags
        }

        // The sinks don't mark edits made while reloading; mark them so a
        // failed write is detectable below.
        isDirtyColors = true
        isDirtyPalettes = true
        isDirtyTags = true
        // Photos not yet written go straight to the new store with their palettes.
        let freshPhotos = Set(pendingSourceImages.keys)
        persistColors(colors)
        persistPalettes(palettes)
        persistTags(customTags)
        // Photos live only on the records: copy them across with the palettes.
        // Replacing with iCloud's library carries nothing from this device.
        let carriesPhotos = !(enabled && choice == .replaceWithICloud)
        let photosCarried = previous.container.map { old in
            !carriesPhotos || carrySourceImages(of: carried.palettes.map(\.id), skipping: freshPhotos, from: old)
        } ?? true
        guard !isDirtyColors, !isDirtyPalettes, !isDirtyTags, photosCarried else {
            // A write failed: go back to the store we came from.
            container = previous.container
            storeMode = previous.mode
            load()
            isDirtyColors = false
            isDirtyPalettes = false
            isDirtyTags = false
            isReloading = false
            return false
        }

        defaults.set(enabled, forKey: ICloudSync.enabledKey)
        iCloudStoreUnavailable = false
        lastSyncDate = nil
        lastSyncError = nil
        reloadResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self.isReloading = false
        }
        return true
    }

    /// Snapshot of the whole library for "Export Library".
    func libraryExport(now: Date = .now) -> LibraryExport {
        LibraryExport(
            exportedAt: now,
            colors: colors.map {
                LibraryExport.Color(id: $0.id, name: $0.name, hex: $0.HEX,
                                    isFavorite: $0.isFavorite, isGenerated: $0.isGenerated)
            },
            palettes: palettes.map { palette in
                LibraryExport.Palette(
                    id: palette.id,
                    name: palette.name,
                    isFavorite: palette.isFavorite,
                    isGenerated: palette.isGenerated,
                    colors: palette.paletteColors.map {
                        LibraryExport.Swatch(name: $0.name, hex: $0.hex, role: $0.role)
                    }
                )
            },
            customTags: customTags
        )
    }

    // MARK: - Duplicate checks

    /// Returns an existing palette containing the same colors (hex codes,
    /// order- and case-insensitive), if any.
    func existingPalette(matching hexes: [String]) -> PaletteViewModel? {
        let normalized = Set(hexes.map { $0.lowercased() })
        guard !normalized.isEmpty else { return nil }
        return palettes.first { Set($0.hexCodes.map { $0.lowercased() }) == normalized }
    }

    /// Returns the library color with this hex, if any.
    func existingColor(hex: String) -> ColorViewModel? {
        colors.first { $0.HEX.caseInsensitiveCompare(hex) == .orderedSame }
    }

    /// Every library color name, for naming a new color around them.
    var colorNameSet: Set<String> { Set(colors.map(\.name)) }

    /// An auto-name for `hex` that no library color already uses.
    func uniqueColorName(forHex hex: String) -> String {
        ColorNamer.name(forHex: hex, avoiding: colorNameSet)
    }

    /// `preferred` if no library color uses it, else a fresh name for `hex`.
    func uniqueColorName(preferred: String, forHex hex: String) -> String {
        let trimmed = NameCase.titled(preferred)
        guard !trimmed.isEmpty, existingColor(named: trimmed) == nil else { return uniqueColorName(forHex: hex) }
        return trimmed
    }

    /// Returns the palette with this name (case-insensitive), if any.
    func existingPalette(named name: String) -> PaletteViewModel? {
        let titled = NameCase.titled(name)
        return palettes.first { $0.name.caseInsensitiveCompare(titled) == .orderedSame }
    }

    /// Returns the library color with this name (case-insensitive), if any.
    func existingColor(named name: String) -> ColorViewModel? {
        let titled = NameCase.titled(name)
        return colors.first { $0.name.caseInsensitiveCompare(titled) == .orderedSame }
    }

    // MARK: - Favorites

    /// Sets every id in `ids` to `favorite`. The direction is decided by the
    /// caller (from the first-selected item's current state).
    func setColorsFavorite(_ ids: Set<UUID>, favorite: Bool) {
        guard !ids.isEmpty else { return }
        for i in colors.indices where ids.contains(colors[i].id) {
            colors[i].isFavorite = favorite
        }
    }

    func setPalettesFavorite(_ ids: Set<UUID>, favorite: Bool) {
        guard !ids.isEmpty else { return }
        for i in palettes.indices where ids.contains(palettes[i].id) {
            palettes[i].isFavorite = favorite
        }
    }

    // MARK: - Custom Tags

    /// Adds a new app-wide custom tag. Returns `false` (no-op) if `name` is
    /// empty/whitespace-only, or case-insensitively collides with one of
    /// `ColorRole.defaults` or an existing custom tag.
    @discardableResult
    func addCustomTag(_ name: String) -> Bool {
        let trimmed = NameLimit.clamp(name.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return false }
        guard !isReservedOrExistingTag(trimmed) else { return false }
        customTags.append(trimmed)
        return true
    }

    /// Renames a custom tag and rewrites `role` on every palette color using
    /// it. No-op if `old` isn't a known custom tag, `new` is empty, or `new`
    /// case-insensitively collides with a default role or a *different*
    /// existing custom tag.
    func renameCustomTag(_ old: String, to new: String) {
        guard let index = customTags.firstIndex(where: { $0.caseInsensitiveCompare(old) == .orderedSame }) else { return }
        let trimmed = NameLimit.clamp(new.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return }
        guard !isReservedOrExistingTag(trimmed, excludingCustomTag: old) else { return }

        let previousName = customTags[index]
        customTags[index] = trimmed
        rewritePaletteColorRoles(from: previousName, to: trimmed)
    }

    /// Deletes a custom tag and clears the `role` (to `nil`) on every
    /// palette color that used it. No-op if `name` isn't a known custom tag.
    func deleteCustomTag(_ name: String) {
        guard let index = customTags.firstIndex(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        let removedName = customTags[index]
        customTags.remove(at: index)
        rewritePaletteColorRoles(from: removedName, to: nil)
    }

    /// True if `name` case-insensitively matches a built-in default role or
    /// an existing custom tag (other than `excluded`, so a rename can keep
    /// its own slot when only its case changes).
    private func isReservedOrExistingTag(_ name: String, excludingCustomTag excluded: String? = nil) -> Bool {
        if ColorRole.defaults.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return true
        }
        return customTags.contains { tag in
            if let excluded, tag.caseInsensitiveCompare(excluded) == .orderedSame { return false }
            return tag.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    /// Rewrites (or clears, if `new` is `nil`) the `role` on every palette
    /// color currently tagged `old` (case-insensitive match). `paletteColors`
    /// is a value-type array, so each mutated palette is reassigned in place
    /// — that reassignment is what fires `$palettes`' existing dirty-marking
    /// and debounced-persist sinks.
    private func rewritePaletteColorRoles(from old: String, to new: String?) {
        for i in palettes.indices {
            var paletteColors = palettes[i].paletteColors
            var changed = false
            for j in paletteColors.indices where paletteColors[j].role?.caseInsensitiveCompare(old) == .orderedSame {
                paletteColors[j].role = new
                changed = true
            }
            if changed {
                palettes[i].paletteColors = paletteColors
            }
        }
    }
}
