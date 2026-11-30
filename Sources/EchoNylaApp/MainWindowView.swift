import AppKit
import EchoNylaCore
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @Environment(AppModel.self) private var model
    @State private var sidebarVisible = true

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            if sidebarVisible {
                SidebarView(selection: $model.selectedTab)
                    .frame(width: 222)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Rectangle()
                    .fill(NylaStyle.hairline)
                    .frame(width: 1)
            }
            VStack(spacing: 0) {
                TopBar(sidebarVisible: $sidebarVisible)
                HStack(spacing: 0) {
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if model.previewPaneShown && model.selectedTab != .settings {
                        Rectangle()
                            .fill(NylaStyle.hairline)
                            .frame(width: 1)
                        PreviewPane()
                            .frame(width: 300)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.22), value: sidebarVisible)
        .animation(.easeInOut(duration: 0.22), value: model.previewPaneShown)
        .ignoresSafeArea(.container, edges: .top)
        .background(WindowBackground().ignoresSafeArea())
        .nylaChrome()
        .frame(minWidth: 1000, minHeight: 600)
        .quickLookPreview($model.quickLookURL, in: model.quickLookItems)
        .onChange(of: model.quickLookURL) { _, url in model.followQuickLook(url) }
        .onAppear {
            FilePreviewKeys.shared.openSelected = { AppModel.shared.quickLookSelected() }
        }
        .onChange(of: model.selectedTab) { _, tab in
            // Each page has its own selection; Files remembers where you were.
            if tab == .files, let cursor = model.files.active.cursor {
                model.select(URL(fileURLWithPath: cursor), count: max(model.files.active.selection.count, 1))
            } else {
                model.select(nil)
            }
        }
        .alert("EchoNyla", isPresented: Binding(
            get: { model.userError != nil },
            set: { if !$0 { model.userError = nil } }
        )) {
            Button("OK", role: .cancel) { model.userError = nil }
        } message: {
            Text(model.userError ?? "")
        }
        .sheet(isPresented: $model.isSetupOpen) {
            SetupHelperView()
                .environment(model)
                .nylaChrome()
        }
    }

    /// The seven pages. There is no toolbar or inspector, so the window never changes shape between pages;
    /// the preview pane is part of the page area, beside it.
    @ViewBuilder
    private var detail: some View {
        switch model.selectedTab {
        case .activity: ActivityTab()
        case .files: FilesTab()
        case .cleanup: CleanUpTab()
        case .reorganize: ReorganizeTab()
        case .find: FindTab()
        case .folders: FoldersTab()
        case .settings: SettingsTab()
        }
    }
}

/// A slim bar above the page: hide the sidebar, jump to Find, and see what's being watched.
/// It is the same on every page, so the window never changes shape.
struct TopBar: View {
    @Binding var sidebarVisible: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            BarButton(symbol: "sidebar.left", help: "Show or hide the sidebar") {
                sidebarVisible.toggle()
            }
            BarButton(symbol: "magnifyingglass", help: "Find a file") {
                model.selectedTab = .find
            }
            Spacer()
            WatchPill()
            BarButton(symbol: "sidebar.right", help: model.previewPaneShown ? "Hide the preview pane" : "Show the preview pane") {
                model.togglePreviewPane()
            }
        }
        .padding(.leading, sidebarVisible ? 16 : 84)
        .padding(.trailing, 18)
        .frame(height: 46)
        .background(NylaStyle.raised(0.025))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(NylaStyle.hairline)
                .frame(height: 1)
        }
    }
}

struct BarButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(hovering ? Color.primary : Color.secondary)
                .frame(width: 30, height: 28)
                .background(hovering ? NylaStyle.wash(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// "Watching 2 folders": a small dot in the skin's accent and a count; click for Settings.
struct WatchPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.selectedTab = .settings
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(model.isWatching ? NylaStyle.brass : Color.secondary)
                    .frame(width: 6, height: 6)
                    .shadow(color: model.isWatching ? NylaStyle.brass.opacity(0.8) : Color.clear, radius: 3)
                Text(summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(NylaStyle.wash(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(NylaStyle.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("What EchoNyla is watching. Click to change it in Settings.")
    }

    private var summary: String {
        let count = (model.watchDownloads ? 1 : 0) + (model.watchDesktop ? 1 : 0) + model.watchedFolders.count
        guard model.isWatching, count > 0 else { return "Not watching" }
        return count == 1 ? "Watching 1 folder" : "Watching \(count) folders"
    }
}

/// The list of pages on the left, with Apple Intelligence's state at the bottom.
struct SidebarView: View {
    @Binding var selection: MainTab
    @Environment(AppModel.self) private var model
    @Namespace private var selectionSpace

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            BrandMark()
                .padding(.bottom, 20)
            ForEach(Array(MainTab.allCases.enumerated()), id: \.element) { index, tab in
                SidebarRow(tab: tab, number: index + 1, isSelected: selection == tab, badge: badge(for: tab), space: selectionSpace) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        selection = tab
                    }
                }
            }
            Spacer(minLength: 12)
            IntelligenceCard()
            QuitButton()
                .padding(.top, 8)
        }
        .padding(.horizontal, 14)
        .padding(.top, 46)
        .padding(.bottom, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SidebarBackground())
    }

    /// Files waiting for a decision on Activity; loose files found on Clean Up.
    private func badge(for tab: MainTab) -> Int? {
        switch tab {
        case .activity:
            let waiting = model.openSuggestions.count
            return waiting > 0 ? waiting : nil
        case .cleanup:
            let rows = model.cleanupRows.count
            return rows > 0 ? rows : nil
        default:
            return nil
        }
    }
}

/// Quits EchoNyla, always in sight: at the bottom of the sidebar and beside Open EchoNyla in the panel.
struct QuitButton: View {
    var body: some View {
        Button {
            NSApp.terminate(nil)
        } label: {
            Label("Quit", systemImage: "power")
        }
        .buttonStyle(.pill)
        .help("Quit EchoNyla")
    }
}

/// The sidebar column, a shade away from the window.
struct SidebarBackground: View {
    var body: some View {
        NylaStyle.sidebarFill
            .ignoresSafeArea()
    }
}

/// The app icon and name at the top of the sidebar (under the window's traffic lights).
struct BrandMark: View {
    var body: some View {
        HStack(spacing: 11) {
            Image(nsImage: SkinStore.shared.iconImage(for: SkinStore.shared.skin))
                .resizable()
                .interpolation(.high)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("EchoNyla")
                    .font(.system(size: 15, weight: .semibold))
                Text("FILE ORGANIZER")
                    .font(.system(size: 9.5, weight: .medium))
                    .tracking(1.5)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
    }
}

struct SidebarRow: View {
    let tab: MainTab
    /// ⌘1 to ⌘7.
    let number: Int
    let isSelected: Bool
    let badge: Int?
    let space: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.symbol)
                    .frame(width: 20)
                    .foregroundStyle(isSelected ? NylaStyle.brass : Color.secondary)
                Text(tab.title)
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                Spacer(minLength: 0)
                if let badge {
                    Text("\(badge)")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NylaStyle.onAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(NylaStyle.brass, in: Capsule())
                }
            }
            .font(.system(size: 14, weight: isSelected ? .medium : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background {
                if isSelected {
                    selectionPill
                } else if hovering {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(NylaStyle.wash(0.05))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(KeyEquivalent(Character(String(number))), modifiers: .command)
        .help("\(tab.title) (⌘\(number))")
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    /// The highlight that slides from page to page: a card in the skin's colour.
    private var selectionPill: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return shape.fill(NylaStyle.surface)
            .overlay(shape.strokeBorder(NylaStyle.wash(NylaStyle.isDark ? 0.08 : 0.1), lineWidth: 1))
            .shadow(color: Color.black.opacity(NylaStyle.isDark ? 0.3 : 0.06), radius: 4, y: 1)
            .matchedGeometryEffect(id: "selection", in: space)
    }
}

/// Apple Intelligence's state, as a small card at the bottom of the sidebar.
struct IntelligenceCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let available = model.aiUnavailableReason == nil
        HStack(spacing: 10) {
            tile(available: available)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.modelName)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(model.aiUnavailableReason ?? (model.claudeAnswers ? "Sends file details to Anthropic" : "On-device, private to this Mac"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(available ? NylaStyle.brass.opacity(0.9) : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxWidth: .infinity)
        .cardSurface(radius: 12)
    }

    /// The Apple Intelligence mark: seven interlaced loops on a light tile.
    private func tile(available: Bool) -> some View {
        IntelligenceMark(available: available)
    }
}

// MARK: - Activity

struct ActivityTab: View {
    @Environment(AppModel.self) private var model
    @State private var confirmNames = false

    var body: some View {
        Page(title: "Activity", subtitle: "Everything EchoNyla moved, renamed or suggested. Anything it did can be undone.",
             accessory: { headerButtons }, content: {
            if let status = model.statusMessage {
                Card {
                    Label(status, systemImage: "checkmark.circle")
                        .font(.callout)
                }
            }
            if model.favoriteFolders.isEmpty {
                SetupPromptCard()
            }
            ActivityRunsCard()
            let waiting = model.openSuggestions
            if !waiting.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        DayLabel("Waiting for you")
                        Spacer()
                        if model.waitingNameCount > 1 {
                            Button("Approve All \(model.waitingNameCount) Names") { confirmNames = true }
                                .buttonStyle(.pill)
                                .confirmationDialog("Rename all \(model.waitingNameCount) waiting files?", isPresented: $confirmNames,
                                                    titleVisibility: .visible) {
                                    Button("Rename All") { model.applyAllWaitingNames() }
                                    Button("Cancel", role: .cancel) {}
                                } message: {
                                    Text("Each file gets the name shown under it and stays where it is. Each rename can be undone in Activity.")
                                }
                        }
                    }
                    Caption("New files EchoNyla wasn't sure about. Nothing moves until you click.")
                    ForEach(waiting) { entry in
                        ActivityRow(entry: entry)
                    }
                }
            }
            // The newest 200 are listed; a big batch keeps the rest for its Undo All.
            let recent = Array(model.activity.lazy.filter { $0.kind != .suggested }.prefix(200))
            if recent.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(watchSummary, systemImage: model.isWatching ? "eye" : "eye.slash")
                        Caption("Nothing yet. Drop a file on the menu-bar icon or panel, or save one to a watched folder.")
                    }
                }
            } else {
                let sections = ActivityGrouping.sections(recent)
                ForEach(0..<sections.count, id: \.self) { index in
                    daySection(sections[index])
                }
            }
        })
    }

    /// Undo Last Move and Clear List sit beside the title.
    private var headerButtons: some View {
        HStack(spacing: 8) {
            if model.lastMove != nil {
                Button("Undo Last Move", systemImage: "arrow.uturn.backward") { model.undoLastMove() }
            }
            // Waiting files stay, so with only those (or nothing) listed there's nothing to clear.
            Button("Clear List") { model.clearActivity() }
                .disabled(!model.activity.contains { $0.kind != .suggested })
        }
        .buttonStyle(.pill)
    }

    private func daySection(_ section: ActivityDaySection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DayLabel(section.title)
            ForEach(section.entries) { entry in
                ActivityRow(entry: entry)
            }
        }
    }

    private var watchSummary: String {
        var places: [String] = []
        if model.watchDownloads { places.append("Downloads") }
        if model.watchDesktop { places.append("Desktop") }
        places += model.watchedFolders.map(\.name)
        guard !places.isEmpty else { return "Not watching any folders. Turn watching on in Settings." }
        let list = places.count == 1 ? places[0] : places.dropLast().joined(separator: ", ") + " and " + (places.last ?? "")
        return "Watching \(list) for new files."
    }
}

// MARK: - Clean up

/// Choose Folder: Downloads, Desktop and Documents, the other folders you cleaned lately, and any other folder.
struct CleanupFolderMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ForEach(model.cleanupMenuFixedFolders, id: \.self) { folder in
                folderButton(folder)
            }
            let recent = model.cleanupMenuRecentFolders
            if !recent.isEmpty {
                Divider()
                ForEach(recent, id: \.self) { folder in
                    folderButton(folder)
                }
            }
            Divider()
            Button("Other Folder…") { model.chooseCleanupFolder() }
        } label: {
            Label("Choose Folder", systemImage: "folder")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .font(.caption.weight(.medium))
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(NylaStyle.wash(0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(NylaStyle.hairline, lineWidth: 1))
        .help("Pick the folder to clean up")
    }

    private func folderButton(_ folder: URL) -> some View {
        let isCurrent = model.cleanupTarget.standardizedFileURL == folder.standardizedFileURL
        return Button {
            model.startCleanup(at: folder)
        } label: {
            if isCurrent {
                Label(folder.lastPathComponent, systemImage: "checkmark")
            } else {
                Text(folder.lastPathComponent)
            }
        }
    }
}

struct CleanUpTab: View {
    @Environment(AppModel.self) private var model
    @State private var confirmMove = false
    @State private var confirmSure = false
    @State private var confirmTrash = false
    @State private var confirmUnsureNames = false

    private var emptyHint: String {
        "Press \(model.cleanupButtonTitle), or choose another folder."
    }

    var body: some View {
        Page(title: "Clean Up", subtitle: "Review a folder's loose files. Nothing moves, gets renamed or goes to Trash until you approve it.") {
            HStack(spacing: 10) {
                Button(model.cleanupButtonTitle, systemImage: "arrow.down.circle") { model.cleanChosenFolder() }
                    .buttonStyle(.brass)
                CleanupFolderMenu()
                Spacer()
                // Only the loose files are asked about: with none, the button would do nothing.
                if model.cleanupFolder != nil, model.aiReady, model.cleanupProgress == nil, model.cleanupProtection == nil,
                   !model.cleanupRows.isEmpty {
                    Button("Ask \(model.modelName) Again", systemImage: "sparkles") { model.askAIAboutCleanup(fresh: true) }
                        .buttonStyle(.pill)
                }
            }
            if let progress = model.cleanupProgress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Caption(progress)
                    Spacer()
                    Button("Stop") { model.stopCleanupReview() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
            if model.aiReady, !model.hasDescribedFolders, !model.favoriteFolders.isEmpty {
                Caption("\(model.modelName) won't suggest any of your folders until one is set to Sort into this, with a note or learned from its files (Folders & Rules). It still offers clearer names.")
            }
            if model.claudeSettings.isOn, model.claudeIsPaused { ClaudeStatusLine(compact: true) }
            if model.cleanupProtectedCount > 0 {
                Caption("Left out \(AppModel.count(model.cleanupProtectedCount, "protected file")) (Never Touch).")
            }
            if model.cleanupFolder == nil {
                ContentUnavailableView("Choose a folder to clean up", systemImage: "sparkles.rectangle.stack",
                                       description: Text(emptyHint))
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else if let reason = model.cleanupProtection {
                Card { Caption("Clean Up leaves \(model.cleanupTitle) alone because \(AppModel.protectionText(reason)). You can change this in Folders & Rules, under Never Touch.") }
            } else if model.cleanupRows.isEmpty && model.trashRows.isEmpty {
                Card { Caption("No loose files to review in \(model.cleanupTitle).") }
            } else {
                summary
                namesCard
                bucketSection(.sure)
                bucketSection(.guess)
                bucketSection(.none)
                groupsSection
                trashSection
                unsureNamesBar
                approveBar
            }
        }
    }

    /// How many files are in each part, at a glance.
    private var summary: some View {
        HStack(spacing: 8) {
            ForEach(CleanupBucket.allCases, id: \.self) { bucket in
                SummaryTile(count: model.cleanupRows(in: bucket).count, label: bucket.title.lowercased())
            }
            if !model.trashRows.isEmpty {
                SummaryTile(count: model.trashRows.count, label: "clutter")
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func bucketSection(_ bucket: CleanupBucket) -> some View {
        let rows = model.cleanupRows(in: bucket)
        // The Sure part also shows when only sure renames are waiting, for its Approve button.
        if !rows.isEmpty || (bucket == .sure && model.selectedSureCount > 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    SectionLabel(heading(bucket))
                    Spacer(minLength: 8)
                    if bucket == .sure {
                        Button("Approve \(model.selectedSureCount) Sure Change\(model.selectedSureCount == 1 ? "" : "s")") { confirmSure = true }
                            .buttonStyle(.brass)
                            .disabled(model.selectedSureCount == 0)
                            .confirmationDialog("Make the checked sure changes?", isPresented: $confirmSure, titleVisibility: .visible) {
                                Button("Apply") { model.moveSelectedCleanupItems(onlySure: true) }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Undo Last Move reverses all of it. Nothing is deleted.")
                            }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)
                ForEach(rows) { row in
                    Divider().opacity(0.5)
                    CleanupRowView(row: row)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    private func heading(_ bucket: CleanupBucket) -> String {
        switch bucket {
        case .sure: return "Sure · checked"
        case .guess: return "Guesses · unchecked"
        case .none: return "No idea · choose a folder"
        }
    }

    @ViewBuilder
    private var groupsSection: some View {
        if !model.folderGroups.isEmpty {
            GroupBox("Suggested new folders") {
                VStack(alignment: .leading, spacing: 10) {
                    Caption("Files that belong together. Groups start unchecked; a folder is created inside \(model.cleanupTitle) only after you approve it. You can edit the name.")
                    ForEach(model.folderGroups) { group in
                        HStack(alignment: .top, spacing: 8) {
                            Toggle("Include group", isOn: Binding(
                                get: { model.selectedGroupIDs.contains(group.id) },
                                set: { model.setFolderGroupSelected(id: group.id, selected: $0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            VStack(alignment: .leading, spacing: 3) {
                                TextField("Folder name", text: Binding(
                                    get: { group.name },
                                    set: { model.renameFolderGroup(id: group.id, to: $0) }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 320)
                                Caption(group.reason)
                                Text(group.files.prefix(4).map(\.lastPathComponent).joined(separator: ", ") + (group.files.count > 4 ? "…" : ""))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder
    private var trashSection: some View {
        if !model.trashRows.isEmpty {
            GroupBox("Clutter you can move to Trash") {
                VStack(alignment: .leading, spacing: 8) {
                    Caption("Installers for apps already in Applications (Downloads only), exact copies of another file here (checked byte for byte), files over 500 MB, and files nobody opened or changed in a year. Always unchecked. Undo Last Move brings them back; only you can empty the Trash.")
                    ForEach(model.trashRows) { row in
                        Toggle(isOn: Binding(
                            get: { row.isSelected },
                            set: { model.setTrashSelected(entryID: row.id, selected: $0) }
                        )) {
                            HStack(spacing: 8) {
                                FileTypeIcon(fileName: row.url.lastPathComponent, size: 22, showsTag: false)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.url.lastPathComponent)
                                    Caption(row.reason)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .filePreview(row.url)
                    }
                    Button("Move Selected to Trash (\(model.selectedTrashCount))", systemImage: "trash") { confirmTrash = true }
                        .disabled(model.selectedTrashCount == 0)
                        .confirmationDialog("Move the selected files to Trash?", isPresented: $confirmTrash, titleVisibility: .visible) {
                            Button("Move to Trash", role: .destructive) { model.moveSelectedInstallersToTrash() }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("You can restore them from Trash.")
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
    }

    /// Every suggested name, old → new, so the ones it isn't sure about can be read before approving.
    @ViewBuilder
    private var namesCard: some View {
        let entries = model.cleanupRows.compactMap { row in
            row.proposedName.map { NameReviewEntry(id: row.id, url: row.url, newName: $0, isSure: row.nameIsSure, isOn: row.renameSelected) }
        }
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SectionLabel("New names · \(entries.count)")
                    Spacer()
                    Caption("Checked names are applied with Approve.")
                }
                NameReviewList(entries: entries) { id, selected in model.setRenameSelected(entryID: id, selected: selected) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    /// Approve All for the names it isn't sure about, after you've looked them over.
    @ViewBuilder
    private var unsureNamesBar: some View {
        let count = model.unsureCleanupNameCount
        if count > 0 {
            HStack {
                Caption("\(count) name\(count == 1 ? "" : "s") \(model.modelName) isn't sure about (marked “not sure”). Look them over, then approve them all at once.")
                Spacer()
                Button("Approve All \(count) Not-Sure Name\(count == 1 ? "" : "s")") { confirmUnsureNames = true }
                    .buttonStyle(.pill)
                    .confirmationDialog("Rename \(count) file\(count == 1 ? "" : "s")?", isPresented: $confirmUnsureNames, titleVisibility: .visible) {
                        Button("Rename All") { model.approveUnsureCleanupNames() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Each file gets the name shown under it and stays where it is. Undo Last Move puts the names back.")
                    }
            }
        }
    }

    private var approveBar: some View {
        HStack {
            Caption("\(model.selectedMoveCount) to move · \(model.selectedRenameCount) to rename · Undo Last Move reverses all of it")
            Spacer()
            if model.lastMove != nil {
                Button("Undo Last Move", systemImage: "arrow.uturn.backward") { model.undoLastMove() }
                    .buttonStyle(.pill)
            }
            Button("Approve", systemImage: "checkmark.circle.fill") { confirmMove = true }
                .buttonStyle(.brass)
                .disabled(model.selectedMoveCount == 0 && model.selectedRenameCount == 0)
                .confirmationDialog("Apply the selected moves and renames?", isPresented: $confirmMove, titleVisibility: .visible) {
                    Button("Apply") { model.moveSelectedCleanupItems() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Undo Last Move reverses all of it. Nothing is deleted.")
                }
        }
    }
}

/// "6 sure": one count above Clean Up's list.
struct SummaryTile: View {
    let count: Int
    let label: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(count)")
                .font(.system(size: 18, weight: .semibold))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .cardSurface(radius: 10)
    }
}

struct CleanupRowView: View {
    @Environment(AppModel.self) private var model
    let row: CleanupEntry
    /// The folder menu's tag for "Any Folder…".
    private static let anyFolderTag = "__any__"

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("Move", isOn: Binding(
                get: { row.isSelected },
                set: { model.setCleanupSelected(entryID: row.id, selected: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(!row.hasTarget)
            .padding(.top, 6)
            FileTypeIcon(fileName: row.url.lastPathComponent, path: row.url.path, size: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.url.lastPathComponent)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if row.chosenFolder == nil, let why = row.suggestionReason.flatMap(SuggestionWhy.from(reason:)) { WhyChip(why: why) }
                    Caption(row.chosenFolder.map { "Your choice: \($0.lastPathComponent)" } ?? row.suggestionReason ?? "No suggestion. Choose a folder.")
                }
                if let summary = row.summary {
                    Caption(summary)
                }
                if let proposed = row.proposedName {
                    Toggle("Rename to “\(proposed)”" + (row.nameIsSure ? "" : " (not sure)"), isOn: Binding(
                        get: { row.renameSelected },
                        set: { model.setRenameSelected(entryID: row.id, selected: $0) }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.caption)
                }
            }
            Spacer(minLength: 6)
            Picker("Folder", selection: Binding(
                get: { row.chosenFolder.map { "chosen:" + $0.path } ?? row.destinationID ?? "" },
                set: { value in
                    if value == Self.anyFolderTag {
                        model.chooseCleanupFolder(entryID: row.id)
                    } else if !value.hasPrefix("chosen:") {
                        model.setCleanupDestination(entryID: row.id, destinationID: value)
                    }
                }
            )) {
                Text("Choose…").tag("")
                ForEach(model.favoriteFolders) { folder in Text(folder.name).tag(folder.id) }
                if let chosen = row.chosenFolder {
                    Text(chosen.lastPathComponent).tag("chosen:" + chosen.path)
                }
                Divider()
                Text("Any Folder…").tag(Self.anyFolderTag)
            }
            .labelsHidden()
            .frame(width: 170)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .filePreview(row.url)
    }
}

// MARK: - Find

struct FindTab: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""

    var body: some View {
        Page(title: "Find", subtitle: "Describe a file in your own words, like “the PDF from the dentist last month” or “screenshots of the EchoLedger report”.") {
            HStack(spacing: 10) {
                TextField("Describe the file…", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.search(text) }
                Button("Find", systemImage: "magnifyingglass") { model.search(text) }
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || model.isSearching)
            }
            if model.isSearching {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Caption("Searching this Mac…")
                }
            }
            if let note = model.searchNote {
                Caption(note)
            }
            Caption(model.aiReady ? "\(model.modelName) turns your words into a search of your home folder, using the same index as Finder."
                    + (model.claudeAnswers ? " What you type is sent to Anthropic; the search itself runs on this Mac." : "")
                    : "Searching names and text for your words. Turn on Apple Intelligence for dates, file types and websites.")
            ForEach(model.searchResults) { result in
                SearchResultRow(result: result)
            }
        }
    }
}

struct SearchResultRow: View {
    @Environment(AppModel.self) private var model
    let result: SearchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                FileTypeIcon(fileName: result.url.lastPathComponent, path: result.url.path, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer()
                Button("Open") { model.open(result.url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([result.url]) }
                Button("What Is This?") { model.explain(result.url) }
                    .disabled(!model.aiReady || model.explaining.contains(result.id))
            }
            .controlSize(.small)
            .filePreview(result.url)
            // Its own line, under the buttons, so the reason is never cut short.
            if !result.reason.isEmpty {
                Text(result.reason)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 42)
            }
            if model.explaining.contains(result.id) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Caption("Reading it…")
                }
                .padding(.leading, 38)
            } else if let explanation = model.explanations[result.id] {
                Caption(explanation)
                    .padding(.leading, 38)
            }
        }
        .padding(8)
        .cardSurface(radius: 10)
    }

    private var detail: String {
        let folder = result.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        guard let modified = result.modified else { return folder }
        return "\(folder) · \(modified.formatted(date: .abbreviated, time: .omitted))"
    }
}

// MARK: - Folders and rules

struct FoldersTab: View {
    @Environment(AppModel.self) private var model
    @State private var editorRule: RuleDraft?

    var body: some View {
        Page(title: "Folders & Rules", subtitle: "Where files can go, and rules that always win. Only Sort-into folders get files from the model.") {
            GroupBox("Favorite folders") {
                VStack(alignment: .leading, spacing: 10) {
                    if model.favoriteFolders.isEmpty {
                        Caption("No favorites yet. Add the folders you save files to, or let EchoNyla suggest some.")
                    } else {
                        Caption("Every favorite is a place to drop files. Only \"Sort into this\" folders get files from \(model.modelName); \"Just for dragging\" folders get only what you drop on them, your rules and your own moves.")
                    }
                    if let progress = model.folderLearnProgress {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Caption(progress)
                            Button("Stop") { model.cancelFolderLearning() }
                                .buttonStyle(.pill)
                        }
                    }
                    ForEach(model.favoriteFolders) { folder in
                        FavoriteFolderRow(folder: folder)
                    }
                    HStack(spacing: 8) {
                        Button("Add Favorite Folder…", systemImage: "folder.badge.plus") { model.addFavoriteFromPanel() }
                        Button("Suggest Folders…", systemImage: "sparkles") { model.isSetupOpen = true }
                    }
                    .buttonStyle(.pill)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            NeverTouchCard()
            FolderCheckCard()
            GroupBox("Rules") {
                VStack(alignment: .leading, spacing: 8) {
                    Caption("A rule matches file types, words in the name, or both, and always wins. A folder used by a rule only gets files that match one of its rules.")
                    ForEach(model.rules) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.name)
                                Caption(ruleSummary(rule))
                            }
                            Spacer()
                            Button("Edit") { editorRule = RuleDraft(rule: rule) }
                            Button(role: .destructive) { model.removeRule(id: rule.id) } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove rule \(rule.name)")
                        }
                    }
                    Button("Add Rule…", systemImage: "plus") { editorRule = RuleDraft(rule: nil) }
                        .disabled(model.favoriteFolders.isEmpty)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
        .sheet(item: $editorRule) { draft in
            RuleEditorView(rule: draft.rule)
                .environment(model)
        }
    }

    private func ruleSummary(_ rule: DestinationRule) -> String {
        let types = rule.extensions.sorted().map { ".\($0)" }.joined(separator: ", ")
        let words = rule.keywords.joined(separator: ", ")
        let match = [types, words].filter { !$0.isEmpty }.joined(separator: " · ")
        return "\(match) → \(model.destinationName(for: rule.destinationID) ?? "Missing folder")"
    }
}

/// Never Touch: folders whose files are never renamed, moved or read for Apple Intelligence by
/// themselves. Your own list, and the project folders found automatically, with Allow Anyway.
struct NeverTouchCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GroupBox("Never Touch") {
            VStack(alignment: .leading, spacing: 8) {
                Caption("Nothing in these folders is renamed or moved by itself, and their files are never sent to Anthropic. Project folders are protected too: code (with .git, package.json and the like), Python setups, websites and saved course pages.")
                if model.neverTouch.folders.isEmpty {
                    Caption("No folders on your list yet.")
                }
                ForEach(model.neverTouch.folders, id: \.self) { path in
                    HStack(spacing: 8) {
                        folderIcon
                        Text(URL(fileURLWithPath: path).lastPathComponent)
                        // Renamed, moved or on a disk that isn't connected: this entry protects nothing now.
                        if !FileManager.default.fileExists(atPath: path) {
                            Caption("Not found")
                                .help("This folder was moved or renamed, or its disk isn't connected, so nothing is protected by it now. Remove it and add the folder again.")
                        }
                        Caption(shortPath(path))
                            .lineLimit(1)
                            .truncationMode(.head)
                        Spacer()
                        Button("Remove") { model.removeNeverTouchFolder(path) }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add Folder…", systemImage: "folder.badge.plus") { model.addNeverTouchFolder() }
                    .buttonStyle(.pill)
                if !model.neverTouch.found.isEmpty {
                    Text("Protected automatically")
                        .font(.callout.weight(.medium))
                        .padding(.top, 4)
                    ForEach(model.neverTouch.found) { found in
                        let allowed = model.neverTouch.isAllowed(found.path)
                        // Allowed here, but still inside a folder on your list or another project.
                        let stillProtected = allowed ? model.protection(for: URL(fileURLWithPath: found.path), isFolder: true) : nil
                        HStack(spacing: 8) {
                            folderIcon
                            Text(URL(fileURLWithPath: found.path).lastPathComponent)
                            Caption(stillProtected.map { "Still protected: \(AppModel.protectionText($0))" } ?? (allowed ? "Allowed" : "has \(found.marker)"))
                            Caption(shortPath(found.path))
                                .lineLimit(1)
                                .truncationMode(.head)
                            Spacer()
                            Button(allowed ? "Protect Again" : "Allow Anyway") { model.setNeverTouchAllowed(found.path, !allowed) }
                                .buttonStyle(.borderless)
                                .help(allowed ? "Protect this folder again" : "Not a project, so EchoNyla may sort its files")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onAppear { model.refreshNeverTouchFound() }
    }

    private var folderIcon: some View {
        Image(nsImage: NSWorkspace.shared.icon(for: .folder))
            .resizable()
            .frame(width: 18, height: 18)
    }

    private func shortPath(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

/// One favorite folder: Sort into this or Just for dragging, and for Sort-into folders the note and
/// what was learned from the files in it.
struct FavoriteFolderRow: View {
    @Environment(AppModel.self) private var model
    let folder: FavoriteFolder

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                    .resizable()
                    .frame(width: 22, height: 22)
                Text(folder.name)
                    .font(.callout.weight(.medium))
                Spacer()
                Picker("Use", selection: Binding(
                    get: { folder.isSortTarget },
                    set: { model.setFolderSortsInto(id: folder.id, $0) }
                )) {
                    Text("Sort into this").tag(true)
                    Text("Just for dragging").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button("Remove", role: .destructive) { model.removeFavorite(id: folder.id) }
                    .buttonStyle(.borderless)
            }
            if let reason = model.protectedFavorites[folder.id] {
                Label(reason.blocksSorting
                      ? "Protected: \(AppModel.protectionText(reason)). Files go here only when you drop or move them yourself."
                      : "Inside a project folder: \(AppModel.protectionText(reason)). New files can still be sorted here, but nothing in it is renamed, moved out or sent to Claude.",
                      systemImage: "hand.raised")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 30)
            }
            if folder.isSortTarget {
                TextField("What goes here? (Learn From Its Files can write this)", text: Binding(
                    get: { folder.purpose ?? "" },
                    set: { model.setFolderPurpose(id: folder.id, to: $0) }
                ))
                .textFieldStyle(.roundedBorder)
                .padding(.leading, 30)
                HStack(spacing: 10) {
                    Caption(learnedText)
                    Spacer()
                    Button(folder.learnedAt == nil ? "Learn From Its Files" : "Learn Again") { model.learnFolder(id: folder.id) }
                        .buttonStyle(.borderless)
                        .disabled(!model.aiReady || model.learningFolderID != nil || model.protectedFavorites[folder.id] != nil)
                    if model.checkableFolders.contains(where: { $0.id == folder.id }) {
                        Button("Check This Folder") { model.checkFolder(id: folder.id) }
                            .buttonStyle(.borderless)
                            .disabled(!model.aiReady || model.folderCheckProgress != nil)
                    }
                }
                .padding(.leading, 30)
            } else {
                Caption("Only gets files you drop on it, your rules and your own moves.")
                    .padding(.leading, 30)
            }
        }
        .padding(.vertical, 3)
    }

    private var learnedText: String {
        if model.learningFolderID == folder.id { return "\(model.modelName) is looking at the files in it…" }
        guard let date = folder.learnedAt else {
            return "\(model.modelName) hasn't looked at its files yet; it uses the note to decide what goes here."
        }
        let count = folder.learnedFrom ?? 0
        return "Learned from \(count) file\(count == 1 ? "" : "s") on \(date.formatted(date: .abbreviated, time: .omitted))."
    }
}

struct RuleDraft: Identifiable {
    let id = UUID()
    let rule: DestinationRule?
}

struct RuleEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private let originalRule: DestinationRule?
    @State private var name: String
    @State private var extensionsText: String
    @State private var keywordsText: String
    @State private var destinationID: String

    init(rule: DestinationRule?) {
        originalRule = rule
        _name = State(initialValue: rule?.name ?? "")
        _extensionsText = State(initialValue: rule?.extensions.sorted().joined(separator: ", ") ?? "")
        _keywordsText = State(initialValue: rule?.keywords.joined(separator: ", ") ?? "")
        _destinationID = State(initialValue: rule?.destinationID ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(originalRule == nil ? "Add Rule" : "Edit Rule")
                .font(.title2.weight(.semibold))
            TextField("Rule name", text: $name)
            TextField("File types (e.g. pdf, docx)", text: $extensionsText)
            TextField("Words in the file name (e.g. bill, invoice)", text: $keywordsText)
            Picker("Folder", selection: $destinationID) {
                Text("Choose…").tag("")
                ForEach(model.favoriteFolders) { folder in Text(folder.name).tag(folder.id) }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save Rule") {
                    let extensions = Set(extensionsText.split(separator: ",").map {
                        String($0).trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                    }.filter { !$0.isEmpty })
                    let keywords = keywordsText.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    model.saveRule(id: originalRule?.id, name: name, extensions: extensions, keywords: keywords, destinationID: destinationID)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isIncomplete)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            if destinationID.isEmpty { destinationID = model.favoriteFolders.first?.id ?? "" }
        }
    }

    private var isIncomplete: Bool {
        destinationID.isEmpty || (extensionsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  && keywordsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

// MARK: - Settings

struct SettingsTab: View {
    @Environment(AppModel.self) private var model

    private var lastUpdateCheckText: String {
        guard let date = UpdateController.shared.lastCheckDate else { return "Not checked for updates yet." }
        return "Last checked \(date.formatted(date: .abbreviated, time: .shortened))."
    }

    var body: some View {
        @Bindable var model = model
        Page(title: "Settings", subtitle: "How much EchoNyla does on its own, and what it watches.") {
            AppearanceSettings()
            ModelSettings()
            GroupBox("Moving files") {
                VStack(alignment: .leading, spacing: 8) {
                    SettingToggle("Move files it's sure about by itself (with Undo)", isOn: $model.autoMove)
                    Caption("Sure means: one of your rules, a macOS screenshot, the same word in 3+ files you moved to a folder, 3+ files from the same website you moved to one folder, or the model certain about a Sort-into folder, with what's in the file matching that folder better than any other. New folders always wait for you. This also applies to Deep Reorganize and Check This Folder.")
                    Caption("If you undo a move EchoNyla made by itself, it stops moving files like that one on its own. They wait for you to approve them.")
                    if !model.learningNos.isEmpty {
                        HStack(spacing: 8) {
                            Caption("EchoNyla remembers \(model.learningNos.count) undone move\(model.learningNos.count == 1 ? "" : "s").")
                            Button("Forget Them") { model.forgetLearningNos() }
                                .buttonStyle(.borderless)
                                .font(.caption)
                        }
                    }
                    SettingToggle("Rename files it's sure about by itself (with Undo)", isOn: $model.autoRename)
                    Caption("Only files whose old name said nothing, like IMG_4821 or Untitled 3, and only when most of the new name comes from what's in the file. Code, settings, fonts and READMEs keep their names, since other programs look for them by name. Turn both of these off and EchoNyla only suggests: nothing is moved or renamed until you approve it.")
                    SettingToggle("Deep Reorganize: move exact copies to Trash by themselves", isOn: $model.trashExactCopies)
                    Caption("Only a leftover copy next to the one it keeps, like “photo 2.jpg” beside “photo.jpg”, and only when every byte matches. Copies in other folders are listed for you instead. Undo All brings the copies back. Nowhere else does EchoNyla put files in the Trash by itself.")
                    SettingToggle("Show a notification for each automatic move or suggestion", isOn: $model.notificationsEnabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            GroupBox("Watch for new files") {
                VStack(alignment: .leading, spacing: 8) {
                    SettingToggle("Downloads", isOn: $model.watchDownloads)
                    SettingToggle("Desktop (where screenshots go)", isOn: $model.watchDesktop)
                    ForEach(model.watchedFolders) { folder in
                        HStack {
                            Image(systemName: "eye").foregroundStyle(NylaStyle.brass)
                            Text(folder.name)
                            Spacer()
                            Button("Stop Watching") { model.removeWatchedFolder(id: folder.id) }
                                .buttonStyle(.borderless)
                        }
                    }
                    Button("Watch Another Folder…", systemImage: "plus") { model.addWatchedFolder() }
                    Caption("Only files that arrive after watching starts are handled, once they've finished downloading. Files already there are never touched. Partial downloads and installers are left alone. When you move a new file into a favorite folder yourself in Finder, EchoNyla learns from it.")
                    SettingToggle("Weekly reminder when Downloads fills up", isOn: $model.tidyReminderEnabled)
                    Caption("A quiet row in the panel, never a notification: once at least 5 files have sat in Downloads for two weeks. Dismissing it hides it for a week.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            GroupBox("New folder suggestions") {
                VStack(alignment: .leading, spacing: 8) {
                    Stepper(value: Binding(
                        get: { model.minimumRelatedFileCount },
                        set: { model.setMinimumRelatedFileCount($0) }
                    ), in: FolderGroupingSettings.minimumAllowed...FolderGroupingSettings.maximumAllowed) {
                        Text("Minimum related files: \(model.minimumRelatedFileCount)")
                    }
                    Caption("A new folder is only suggested when at least this many files share a specific name (like a client or trip), never a broad word like school or finance. Default: 4.")
                    SettingToggle("Let \(model.modelName) suggest new folders for related files", isOn: $model.aiGroupsEnabled)
                        .disabled(!model.aiEnabled)
                    Caption("Off by default. When on, only for one specific project, trip, class or event with at least \(model.aiGroupMinimum) files. Suggestions always start unchecked.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            GroupBox("Updates") {
                VStack(alignment: .leading, spacing: 8) {
                    SettingToggle("Check for updates automatically", isOn: Binding(
                        get: { UpdateController.shared.automaticallyChecks },
                        set: { UpdateController.shared.setAutomaticallyChecks($0) }
                    ))
                    Caption("EchoNyla looks for a new version when it starts and then every hour.")
                    SettingToggle("Download and install updates automatically", isOn: Binding(
                        get: { UpdateController.shared.automaticallyInstalls },
                        set: { UpdateController.shared.setAutomaticallyInstalls($0) }
                    ))
                    .disabled(!UpdateController.shared.automaticallyChecks)
                    Caption("EchoNyla installs a new version and reopens by itself, once no file is waiting to be filed. Your rules, folders and history stay as they are.")
                    HStack {
                        Text(lastUpdateCheckText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Check for Updates…") { UpdateController.shared.checkForUpdates() }
                            .disabled(!UpdateController.shared.canCheckForUpdates)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            GroupBox("Privacy and safety") {
                VStack(alignment: .leading, spacing: 8) {
                    Label(model.claudeSettings.isOn
                          ? "Your files, rules and history stay on this Mac. With Claude on, the details listed under Apple Intelligence and Claude are sent to Anthropic with your key. EchoNyla has no analytics. Otherwise it only goes online to check for a new version of itself (GitHub). macOS may download Apple's own speech recognition for your language the first time it listens to a recording."
                          : "Files, names, contents, rules and learning stay on this Mac. EchoNyla has no analytics. It only goes online to check for a new version of itself (GitHub). macOS may download Apple's own speech recognition for your language the first time it listens to a recording.", systemImage: "lock.shield")
                        .fixedSize(horizontal: false, vertical: true)
                    Label("Nothing is ever permanently deleted. Every move and rename can be undone from Activity or Undo Last Move.", systemImage: "arrow.uturn.backward.circle")
                        .fixedSize(horizontal: false, vertical: true)
                    Label("Files go to the Trash only when you choose them, or when Deep Reorganize finds exact copies (checked byte for byte, with that setting on). Undo brings them back; only you can empty the Trash.", systemImage: "hand.raised")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
    }
}
