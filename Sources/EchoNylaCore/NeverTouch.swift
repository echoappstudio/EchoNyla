import Foundation

// MARK: - Never Touch

/// Why a file or folder is never renamed or moved by itself.
public enum NeverTouchReason: Equatable, Sendable {
    /// Inside a folder on your Never Touch list.
    case listed(folder: String)
    /// Inside a folder that looks like a project: it holds `.git`, `.obsidian`, `Package.swift` and the like.
    case automatic(folder: String, marker: String)

    /// The protected folder (the listed one, or the project folder).
    public var folder: String {
        switch self {
        case .listed(let folder), .automatic(let folder, _): folder
        }
    }

    /// Files may not be sorted INTO a folder protected this way. Your own list blocks it; a project
    /// EchoNyla found by itself doesn't stop a favorite you added there from getting new files
    /// (what's already inside is still never renamed, moved out or sent to Claude).
    public var blocksSorting: Bool {
        if case .listed = self { return true }
        return false
    }

    /// "On your list" or "has .git", for the UI.
    public var label: String {
        switch self {
        case .listed: "On your list"
        case .automatic(_, let marker): "has \(marker)"
        }
    }
}

/// A folder that was protected automatically, found during a scan, and what it holds.
public struct NeverTouchFound: Codable, Equatable, Sendable, Identifiable {
    public var id: String { path }
    public let path: String
    public let marker: String

    public init(path: String, marker: String) {
        self.path = path
        self.marker = marker
    }
}

/// What you set for Never Touch: your own folders, the project folders found so far, and the ones
/// you said are not projects ("Allow anyway"). All paths are kept in `NeverTouch.normalized` form.
public struct NeverTouchSettings: Codable, Equatable, Sendable {
    /// Your list: nothing inside these folders, at any depth, is renamed or moved by itself.
    public var folders: [String]
    /// "Allow anyway": automatic protection is off for exactly these folders. Your list still wins.
    public var allowed: [String]
    /// Folders protected automatically that scans came across, for the list in Folders & Rules.
    public var found: [NeverTouchFound]

    public init(folders: [String] = [], allowed: [String] = [], found: [NeverTouchFound] = []) {
        self.folders = folders.map(NeverTouch.normalized)
        self.allowed = allowed.map(NeverTouch.normalized)
        self.found = found
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Your own list and allowed folders must read cleanly (otherwise the whole saved list is kept
        // aside, never saved over); a found entry this version can't read is just dropped.
        folders = try container.decodeIfPresent([String].self, forKey: .folders) ?? []
        allowed = try container.decodeIfPresent([String].self, forKey: .allowed) ?? []
        found = ((try? container.decodeIfPresent([Lenient<NeverTouchFound>].self, forKey: .found)) ?? []).compactMap(\.value)
    }

    /// The most found folders kept.
    public static let foundLimit = 200

    /// Adds a folder to your list (once). Returns false when it was already there.
    @discardableResult
    public mutating func add(_ path: String) -> Bool {
        let path = NeverTouch.normalized(path.trimmingCharacters(in: .whitespacesAndNewlines))
        // An empty path (or the disk itself) would protect every file on the Mac.
        guard !path.isEmpty, path != "/", !folders.contains(path) else { return false }
        folders.append(path)
        return true
    }

    public mutating func remove(_ path: String) {
        let path = NeverTouch.normalized(path)
        folders.removeAll { $0 == path }
    }

    /// "Allow anyway" (true) or "Protect again" (false) for an automatically protected folder.
    public mutating func setAllowed(_ path: String, _ allowedAnyway: Bool) {
        let path = NeverTouch.normalized(path)
        allowed.removeAll { $0 == path }
        if allowedAnyway { allowed.append(path) }
    }

    public func isAllowed(_ path: String) -> Bool {
        allowed.contains(NeverTouch.normalized(path))
    }

    /// Remembers project folders a scan came across. Returns true when something new was added.
    @discardableResult
    public mutating func remember(_ discovered: [NeverTouchFound]) -> Bool {
        var changed = false
        // Once the list is full, new finds are still protected (the check sees them) but not listed,
        // so the list doesn't change on every scan.
        for item in discovered where found.count < Self.foundLimit && !found.contains(where: { $0.path == item.path }) {
            found.append(item)
            changed = true
        }
        if changed { found.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending } }
        return changed
    }

    /// Forgets found folders that are gone from disk.
    public mutating func forgetMissing(fileManager: FileManager = .default) {
        found.removeAll { !fileManager.fileExists(atPath: $0.path) }
        // A folder that's no longer a project (its .git or CLAUDE.md was removed) isn't shown as one,
        // and one whose marker changed (.git gone, CLAUDE.md added) shows the one it has now.
        found = found.compactMap { item in
            guard let marker = NeverTouch.markerName(inFolder: item.path, fileManager: fileManager) else { return nil }
            return marker == item.marker ? item : NeverTouchFound(path: item.path, marker: marker)
        }
    }

    // MARK: Saving, and the old Deep Reorganize list

    /// Where the settings are kept.
    public static let key = "EchoNyla.neverTouch.v1"
    /// Deep Reorganize's old "Don't touch" list (before Never Touch). Still read, never removed, so
    /// an older EchoNyla keeps its list after a downgrade.
    public static let legacyReorganizeKey = "EchoNyla.reorganize.skip.v1"

    private struct LegacyFolder: Decodable {
        let path: String
        let bookmarkData: Data?

        /// Where the folder is now: the old list followed a moved or renamed folder by its bookmark.
        var currentPath: String? {
            guard let bookmarkData else { return nil }
            var stale = false
            for options: URL.BookmarkResolutionOptions in [[.withoutUI, .withoutMounting], [.withSecurityScope, .withoutUI, .withoutMounting]] {
                if let url = try? URL(resolvingBookmarkData: bookmarkData, options: options, relativeTo: nil, bookmarkDataIsStale: &stale) {
                    return url.standardizedFileURL.path
                }
            }
            return nil
        }
    }

    /// Where an unreadable saved list is copied before anything is saved over it.
    public static let unreadableKey = "EchoNyla.neverTouch.v1.unreadable"

    /// The saved settings. The first time (nothing saved under `key` yet), the old Deep Reorganize
    /// list is merged in and the result saved, so it happens only once.
    public static func load(from defaults: UserDefaults) -> NeverTouchSettings {
        if let data = defaults.data(forKey: key) {
            // Saved before: never migrate again, and never overwrite a list this version can't read.
            return (try? JSONDecoder().decode(NeverTouchSettings.self, from: data)) ?? NeverTouchSettings()
        }
        var settings = NeverTouchSettings()
        if let data = defaults.data(forKey: legacyReorganizeKey),
           let legacy = try? JSONDecoder().decode([LegacyFolder].self, from: data) {
            for folder in legacy {
                settings.add(folder.path)
                if let moved = folder.currentPath, moved != folder.path { settings.add(moved) }
            }
        }
        settings.save(to: defaults)
        return settings
    }

    public func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        // A saved list this version couldn't read is kept aside, never lost.
        if let old = defaults.data(forKey: Self.key), (try? JSONDecoder().decode(NeverTouchSettings.self, from: old)) == nil,
           defaults.data(forKey: Self.unreadableKey) == nil {
            defaults.set(old, forKey: Self.unreadableKey)
        }
        defaults.set(data, forKey: Self.key)
    }
}

/// Answers "may EchoNyla rename or move this by itself?". A file is protected when it is inside a
/// folder on your list, or inside a folder that looks like a project (git repositories, Obsidian
/// vaults, Swift, Node and Xcode projects, folders with agent notes), because tools depend on
/// where those files are. Your home folder and its standard folders (Desktop, Documents,
/// Downloads and so on) are never protected automatically, even when a downloaded `package.json`
/// sits in one; the folders inside them can be.
///
/// What each folder holds is looked up once and kept until `resetCache()`, so walking thousands
/// of files stays fast. Safe to use from any thread.
public final class NeverTouch: @unchecked Sendable {
    /// Names that make the folder holding them a project. `.git` may be a folder or, in worktrees
    /// and submodules, a file.
    /// Also code projects in other languages, Python environments (`pyvenv.cfg`, `conda-meta`),
    /// and saved course pages (`imsmanifest.xml`, `_assets`): their files only work by their exact names.
    public static let markerNames = [".git", ".obsidian", "AGENTS.md", "CLAUDE.md", "Package.swift", "package.json",
                                     "pyvenv.cfg", "conda-meta", "node_modules", "pnpm-workspace.yaml", "pnpm-lock.yaml",
                                     "package-lock.json", "yarn.lock", "deno.json", "tsconfig.json", "requirements.txt",
                                     "pyproject.toml", "setup.py", "Pipfile", "Cargo.toml", "go.mod", "Gemfile",
                                     "composer.json", "pom.xml", "build.gradle", "CMakeLists.txt", "Makefile", "Podfile",
                                     "imsmanifest.xml", "_assets"]
    /// A website: a page, stylesheet or script next to one of these folders.
    public static let webFolderNames: Set<String> = ["assets", "css", "fonts", "img", "images", "js", "scripts", "static",
                                                     "styles", "webfonts"]
    static let webFileExtensions: Set<String> = ["css", "htm", "html", "js"]
    /// What a website folder shows in the UI ("has web page files").
    public static let webMarker = "web page files"
    /// Endings that do the same (Xcode projects and workspaces).
    public static let markerSuffixes = [".xcodeproj", ".xcworkspace"]
    /// Folders in your home folder that are never protected automatically.
    public static let standardFolderNames = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]

    public let settings: NeverTouchSettings
    public let home: String
    /// Compared in lower case: Mac disks ignore case, so "~/downloads" is Downloads.
    private let listed: [String]
    private let allowed: Set<String>
    private let guarded: Set<String>
    private let cloudStorage: String
    private let iCloudDrive: String
    private let fileManager: FileManager

    private let lock = NSLock()
    /// What each folder holds that makes it a project ("" for nothing), by normalized path.
    private var markers: [String: String] = [:]
    private var discoveredFolders: [String: String] = [:]

    public init(settings: NeverTouchSettings, home: String = NSHomeDirectory(), fileManager: FileManager = .default) {
        self.settings = settings
        self.fileManager = fileManager
        let home = Self.normalized(home)
        self.home = home
        listed = settings.folders.map { Self.normalized($0).lowercased() }.filter { !$0.isEmpty && $0 != "/" }
        allowed = Set(settings.allowed.map { Self.normalized($0).lowercased() })
        // iCloud Drive and cloud storage roots (Dropbox, OneDrive…) and their standard folders are
        // like home: a stray package.json there must not lock everything under them.
        cloudStorage = (home + "/Library/CloudStorage").lowercased()
        iCloudDrive = (home + "/Library/Mobile Documents/com~apple~CloudDocs").lowercased()
        var guarded: Set<String> = [home.lowercased(), "/", iCloudDrive]
        for name in Self.standardFolderNames {
            guarded.insert(Self.normalized(home + "/" + name).lowercased())
            guarded.insert(iCloudDrive + "/" + name.lowercased())
        }
        self.guarded = guarded
    }

    /// One form for every path: symlinks resolved (so /var and /private/var agree), `.` and `..`
    /// removed, no trailing slash.
    public static func normalized(_ path: String) -> String {
        guard !path.isEmpty else { return path }
        var clean = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        while clean.count > 1 && clean.hasSuffix("/") { clean.removeLast() }
        return clean
    }

    /// True when `path` is `folder` or inside it (both already normalized).
    static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    /// Why `url` must be left alone, or nil when EchoNyla may rename or move it. `isFolder` saves a
    /// lookup when the caller already knows; a folder is checked for markers itself, a file only
    /// through the folders above it.
    public func protection(for url: URL, isFolder: Bool? = nil) -> NeverTouchReason? {
        protection(forPath: url.path, isFolder: isFolder)
    }

    public func protection(forPath rawPath: String, isFolder: Bool? = nil) -> NeverTouchReason? {
        let folderItself: Bool
        if let isFolder {
            folderItself = isFolder
        } else {
            var directory: ObjCBool = false
            folderItself = fileManager.fileExists(atPath: rawPath, isDirectory: &directory) && directory.boolValue
        }
        // A file is judged by where it sits, not where a symlink points: a link inside a repo is
        // the repo's, even when it points elsewhere.
        let path: String
        if folderItself {
            path = Self.normalized(rawPath)
        } else {
            let raw = URL(fileURLWithPath: rawPath).standardizedFileURL
            path = Self.normalized(raw.deletingLastPathComponent().path) + "/" + raw.lastPathComponent
        }
        let key = path.lowercased()
        if let index = listed.firstIndex(where: { Self.isInside(key, $0) }) {
            return .listed(folder: settings.folders.indices.contains(index) ? Self.normalized(settings.folders[index]) : listed[index])
        }
        // The nearest folder with a marker protects the file. A folder that's only a guess (code,
        // a website, linked pages) inside a real project (.git, package.json…) gives way to that
        // project, so Never Touch shows "App" rather than "App/Sources".
        var current = folderItself ? path : Self.parent(of: path)
        var guess: (folder: String, marker: String)?
        while let folder = current {
            if isStop(folder) { break }
            let folderKey = folder.lowercased()
            if !isGuarded(folderKey), !allowed.contains(folderKey), let marker = marker(in: folder) {
                if !Self.guessedMarkers.contains(marker) { return found(folder, marker) }
                if guess == nil { guess = (folder, marker) }
            }
            current = Self.parent(of: folder)
        }
        return guess.map { found($0.folder, $0.marker) }
    }

    /// Markers that are a judgement from what a folder holds, not a project file.
    static let guessedMarkers: Set<String> = [webMarker, linkedPagesMarker, codeMarker, "scripts", "src"]

    private func found(_ folder: String, _ marker: String) -> NeverTouchReason {
        lock.lock()
        discoveredFolders[folder] = marker
        lock.unlock()
        return .automatic(folder: folder, marker: marker)
    }

    public func isProtected(_ url: URL, isFolder: Bool? = nil) -> Bool {
        protection(for: url, isFolder: isFolder) != nil
    }

    /// The automatically protected folders found since the last `resetCache()`, for the list in Folders & Rules.
    public var discovered: [NeverTouchFound] {
        lock.lock()
        defer { lock.unlock() }
        return discoveredFolders.map { NeverTouchFound(path: $0.key, marker: $0.value) }.sorted { $0.path < $1.path }
    }

    /// Forgets what each folder holds (call at the start of a run, so new projects are seen).
    public func resetCache() {
        lock.lock()
        markers = [:]
        discoveredFolders = [:]
        lock.unlock()
    }

    /// How many folders' contents are cached (for tests).
    public var cachedFolderCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return markers.count
    }

    // MARK: Helpers

    /// The walk up stops at your home folder (never protected itself), the disk's root and a disk under /Volumes.
    private func isGuarded(_ folderKey: String) -> Bool {
        if guarded.contains(folderKey) { return true }
        // A cloud provider's folder (…/CloudStorage/Dropbox) and its standard folders (…/Dropbox/Documents).
        guard let parent = Self.parent(of: folderKey) else { return false }
        if parent == cloudStorage { return true }
        let name = (folderKey as NSString).lastPathComponent
        return Self.parent(of: parent) == cloudStorage && Self.standardFolderNames.contains { $0.lowercased() == name }
    }

    private func isStop(_ folder: String) -> Bool {
        if folder == "/" || folder.lowercased() == home.lowercased() { return true }
        let parts = folder.split(separator: "/")
        return parts.count <= 2 && parts.first == "Volumes"
    }

    private static func parent(of path: String) -> String? {
        guard path != "/", !path.isEmpty else { return nil }
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    /// The first marker directly in `folder`, or nil. Looked up once per folder.
    private func marker(in folder: String) -> String? {
        lock.lock()
        if let known = markers[folder] {
            lock.unlock()
            return known.isEmpty ? nil : known
        }
        lock.unlock()
        let found = Self.findMarker(in: folder, fileManager: fileManager)
        lock.lock()
        markers[folder] = found ?? ""
        lock.unlock()
        return found
    }

    /// The project marker directly in `folder` now (".git", "CLAUDE.md"...), or nil.
    public static func markerName(inFolder folder: String, fileManager: FileManager = .default) -> String? {
        findMarker(in: folder, fileManager: fileManager)
    }

    private static func findMarker(in folder: String, fileManager: FileManager) -> String? {
        guard let names = try? fileManager.contentsOfDirectory(atPath: folder) else { return nil }
        let present = Set(names.map { $0.lowercased() })
        if let name = markerNames.first(where: { present.contains($0.lowercased()) }) { return name }
        for suffix in markerSuffixes {
            if names.contains(where: { $0.lowercased().hasSuffix(suffix) && $0.count > suffix.count }) { return suffix }
        }
        // A website: index.html, styles.css or a page renamed long ago, next to its css, fonts or images folder.
        let hasWebFile = names.contains { webFileExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        if hasWebFile, names.contains(where: { name in
            guard webFolderNames.contains(name.lowercased()) else { return false }
            var directory: ObjCBool = false
            return fileManager.fileExists(atPath: folder + "/" + name, isDirectory: &directory) && directory.boolValue
        }) {
            return webMarker
        }
        // Saved pages that link to each other or to a picture beside them (an offline copy of a
        // course or a site): renaming any of them breaks the links. A page that only links out
        // to the web doesn't count, so a folder of single saved pages can still be tidied.
        if linksToNeighbours(in: folder, names: names) { return linkedPagesMarker }
        // Scripts and programs find their files by name: a folder with code in it, or a scripts or
        // src folder with code, is a project even without a package.json or .git (a test data set
        // with its generator, a Codex task's work folder).
        if names.contains(where: { codeExtensions.contains(($0 as NSString).pathExtension.lowercased()) }) { return codeMarker }
        for name in names where codeFolderNames.contains(name.lowercased()) {
            if let inside = try? fileManager.contentsOfDirectory(atPath: folder + "/" + name),
               inside.contains(where: { codeExtensions.contains(($0 as NSString).pathExtension.lowercased()) }) {
                return name
            }
        }
        return nil
    }

    /// What a folder with code in it shows in the UI ("has code files").
    public static let codeMarker = "code files"
    /// Programs and scripts (not web pages or settings, which have their own checks).
    static let codeExtensions: Set<String> = ["bash", "c", "cpp", "cs", "go", "ipynb", "java", "js", "kt", "lua", "m", "mjs",
                                              "php", "pl", "py", "rb", "rs", "sh", "swift", "ts", "zsh"]
    /// Folders that hold a project's code.
    static let codeFolderNames: Set<String> = ["scripts", "src"]

    /// What a folder of linked pages shows in the UI ("has linked web pages").
    public static let linkedPagesMarker = "linked web pages"
    /// At most this many pages, and this many bytes of each, are read to look for links.
    static let pagesRead = 20
    static let pageBytesRead = 512 * 1024

    /// True when a page in `folder` links (href or src) to another file or folder there by name.
    static func linksToNeighbours(in folder: String, names: [String]) -> Bool {
        let pages = names.filter { ["htm", "html"].contains(($0 as NSString).pathExtension.lowercased()) }
        guard !pages.isEmpty, names.count > 1 else { return false }
        let neighbours = Set(names.map { $0.lowercased() })
        for page in pages.sorted().prefix(pagesRead) {
            guard let handle = FileHandle(forReadingAtPath: folder + "/" + page) else { continue }
            let data = (try? handle.read(upToCount: pageBytesRead)) ?? Data()
            try? handle.close()
            let text = String(decoding: data, as: UTF8.self)
            for target in linkTargets(in: text) where target != page.lowercased() && neighbours.contains(target) {
                return true
            }
        }
        return false
    }

    /// The first part of each relative link in `html` ("Key Terms.html", "images" for
    /// "images/logo.png"), lowercased and decoded. Web addresses, anchors and mail links are left out.
    static func linkTargets(in html: String) -> Set<String> {
        guard let pattern = try? NSRegularExpression(pattern: #"(?:href|src)\s*=\s*["']([^"'#?]+)"#, options: [.caseInsensitive]) else { return [] }
        var targets: Set<String> = []
        let range = NSRange(html.startIndex..., in: html)
        for match in pattern.matches(in: html, range: range) {
            guard let found = Range(match.range(at: 1), in: html) else { continue }
            var link = String(html[found]).trimmingCharacters(in: .whitespaces)
            let lower = link.lowercased()
            if lower.contains("://") || lower.hasPrefix("//") || lower.hasPrefix("/") || lower.hasPrefix("mailto:")
                || lower.hasPrefix("data:") || lower.hasPrefix("javascript:") || lower.hasPrefix("tel:") { continue }
            while link.hasPrefix("./") { link.removeFirst(2) }
            guard let first = link.split(separator: "/").first, first != ".." else { continue }
            let part = String(first)
            targets.insert((part.removingPercentEncoding ?? part).lowercased())
        }
        return targets
    }
}

// MARK: - Names that must stay

/// Files that programs find by their exact name: code, settings, styles, fonts, and READMEs and
/// licenses. A new name never helps you find them and can break whatever uses them, so they're
/// never renamed by itself or offered a new name (you can still rename one yourself).
public enum KeepsItsName {
    static let extensions: Set<String> = [
        "a", "astro", "bash", "bat", "c", "cc", "cfg", "cjs", "class", "conf", "cpp", "cs", "css", "cts", "dylib", "env",
        "eot", "go", "gradle", "h", "hpp", "ini", "jar", "java", "js", "json", "json5", "jsonc", "jsx", "kt", "kts", "less",
        "lock", "lua", "m", "map", "mjs", "mm", "mts", "o", "otf", "php", "pl", "plist", "properties", "ps1", "py", "pyc",
        "pyd", "pyi", "pyo", "rb", "rs", "sass", "scss", "sh", "so", "svelte", "swift", "toml", "ts", "tsx", "ttf", "vue",
        "wasm", "whl", "woff", "woff2", "xcconfig", "xml", "yaml", "yml", "zsh",
        // Build caches: compilers look these up by name.
        "d", "dia", "ipynb", "modulemap", "pcm", "swiftdoc", "swiftinterface", "swiftmodule", "swiftsourceinfo",
    ]
    /// Names (without the ending) that stay, whatever the ending: README.md, LICENSE, index.html…
    static let stems: Set<String> = [
        "agents", "authors", "changelog", "claude", "code_of_conduct", "contributing", "contributors", "copying",
        "dockerfile", "gemfile", "index", "license", "licence", "makefile", "notice", "podfile", "procfile", "rakefile",
        "readme", "security",
    ]

    public static func applies(to fileName: String) -> Bool {
        let name = fileName as NSString
        if extensions.contains(name.pathExtension.lowercased()) { return true }
        let stem = name.deletingPathExtension.lowercased()
        return stems.contains(stem) || stems.contains { stem.hasPrefix($0 + "-") || stem.hasPrefix($0 + "_") }
    }
}

/// Decodes one element of a list, or nothing when it can't be read, so one bad entry doesn't lose the rest.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
