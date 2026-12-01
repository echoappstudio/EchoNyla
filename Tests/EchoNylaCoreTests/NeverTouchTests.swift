import XCTest
@testable import EchoNylaCore

final class NeverTouchTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        root = fileManager.temporaryDirectory.appendingPathComponent("NeverTouchTests-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        for name in ["Desktop", "Documents", "Downloads", "Pictures"] {
            try fileManager.createDirectory(at: home.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: root)
    }

    @discardableResult
    private func folder(_ relative: String) throws -> URL {
        let url = home.appendingPathComponent(relative, isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func file(_ relative: String) throws -> URL {
        let url = home.appendingPathComponent(relative)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        return url
    }

    private func checker(_ settings: NeverTouchSettings = NeverTouchSettings()) -> NeverTouch {
        NeverTouch(settings: settings, home: home.path)
    }

    private func path(_ relative: String) -> String {
        NeverTouch.normalized(home.appendingPathComponent(relative).path)
    }

    func testListedFolderProtectsEverythingInsideAtAnyDepth() throws {
        let keep = try folder("Documents/Taxes")
        let deep = try file("Documents/Taxes/2025/April/w2.pdf")
        let outside = try file("Documents/Taxes-old/w2.pdf")
        let never = checker(NeverTouchSettings(folders: [keep.path]))
        XCTAssertEqual(never.protection(for: deep), .listed(folder: path("Documents/Taxes")))
        XCTAssertEqual(never.protection(for: keep, isFolder: true), .listed(folder: path("Documents/Taxes")))
        XCTAssertNil(never.protection(for: outside))
        XCTAssertNil(never.protection(for: try file("Documents/loose.pdf")))
    }

    func testEachMarkerProtectsItsFolder() throws {
        for (index, marker) in NeverTouch.markerNames.enumerated() {
            let project = "Documents/Project\(index)"
            if [".git", ".obsidian", "conda-meta", "node_modules", "_assets"].contains(marker) {
                try folder(project + "/" + marker)
            } else {
                try file(project + "/" + marker)
            }
            let inner = try file(project + "/Sources/deep/notes.txt")
            XCTAssertEqual(checker().protection(for: inner), .automatic(folder: path(project), marker: marker), marker)
        }
    }

    func testGitAsAFileProtects() throws {
        // Worktrees and submodules have a .git file, not a folder.
        try file("Documents/Worktree/.git")
        let inner = try file("Documents/Worktree/README.md")
        XCTAssertEqual(checker().protection(for: inner), .automatic(folder: path("Documents/Worktree"), marker: ".git"))
    }

    func testXcodeProjectAndWorkspaceProtect() throws {
        try folder("Documents/App/App.xcodeproj")
        try folder("Documents/Other/Other.xcworkspace")
        let never = checker()
        XCTAssertEqual(never.protection(for: try file("Documents/App/Sources/main.swift")),
                       .automatic(folder: path("Documents/App"), marker: ".xcodeproj"))
        XCTAssertEqual(never.protection(for: try file("Documents/Other/icon.png")),
                       .automatic(folder: path("Documents/Other"), marker: ".xcworkspace"))
        // The project bundle itself is inside the protected folder.
        XCTAssertNotNil(never.protection(for: home.appendingPathComponent("Documents/App/App.xcodeproj"), isFolder: true))
        XCTAssertEqual(never.protection(for: home.appendingPathComponent("Documents/App"), isFolder: true)?.label, "has .xcodeproj")
    }

    func testStandardFoldersAreNeverProtectedAutomatically() throws {
        // A downloaded package.json or CLAUDE.md sitting loose in Downloads, Desktop or home.
        try file("Downloads/package.json")
        try file("Desktop/CLAUDE.md")
        try file("AGENTS.md")
        let never = checker()
        XCTAssertNil(never.protection(for: try file("Downloads/invoice.pdf")))
        XCTAssertNil(never.protection(for: try file("Desktop/photo.png")))
        XCTAssertNil(never.protection(for: try file("Documents/letter.pdf")))
        XCTAssertNil(never.protection(for: try file("notes.txt")))
        XCTAssertNil(never.protection(for: home.appendingPathComponent("Downloads"), isFolder: true))
        // A project inside Downloads still is.
        try file("Downloads/some-project/package.json")
        XCTAssertEqual(never.protection(for: try file("Downloads/some-project/index.js")),
                       .automatic(folder: path("Downloads/some-project"), marker: "package.json"))
    }

    func testAllowAnywayTurnsOffOnlyThatFolder() throws {
        try file("Documents/Notes/CLAUDE.md")
        try folder("Documents/Notes/Repo/.git")
        let loose = try file("Documents/Notes/todo.md")
        let inRepo = try file("Documents/Notes/Repo/file.swift")
        var settings = NeverTouchSettings()
        settings.setAllowed(home.appendingPathComponent("Documents/Notes").path, true)
        let never = checker(settings)
        XCTAssertNil(never.protection(for: loose))
        // A real project inside it is still protected.
        XCTAssertEqual(never.protection(for: inRepo), .automatic(folder: path("Documents/Notes/Repo"), marker: ".git"))
        // Your own list wins over Allow anyway.
        settings.add(home.appendingPathComponent("Documents/Notes").path)
        XCTAssertEqual(checker(settings).protection(for: loose), .listed(folder: path("Documents/Notes")))
        // Protect again.
        settings.remove(home.appendingPathComponent("Documents/Notes").path)
        settings.setAllowed(home.appendingPathComponent("Documents/Notes/").path, false)
        XCTAssertEqual(checker(settings).protection(for: loose)?.folder, path("Documents/Notes"))
    }

    func testMigrationMergesTheOldListOnceAndKeepsIt() throws {
        let suite = "NeverTouchTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = try JSONSerialization.data(withJSONObject: [
            ["path": "/Users/someone/Documents/Keep", "bookmarkData": ""],
            ["path": "/Users/someone/Documents/Keep/", "bookmarkData": ""]
        ])
        defaults.set(old, forKey: NeverTouchSettings.legacyReorganizeKey)
        var settings = NeverTouchSettings.load(from: defaults)
        XCTAssertEqual(settings.folders, ["/Users/someone/Documents/Keep"])
        // The old key stays, for a downgrade.
        XCTAssertNotNil(defaults.data(forKey: NeverTouchSettings.legacyReorganizeKey))
        // Removing it from the new list sticks: the old list isn't merged a second time.
        settings.remove("/Users/someone/Documents/Keep")
        settings.save(to: defaults)
        XCTAssertEqual(NeverTouchSettings.load(from: defaults).folders, [])
    }

    func testPathsAreNormalized() throws {
        let keep = try folder("Documents/Keep")
        let inner = try file("Documents/Keep/a.txt")
        // Trailing slash.
        XCTAssertNotNil(checker(NeverTouchSettings(folders: [keep.path + "/"])).protection(for: inner))
        // /var and /private/var name the same folder (temporary folders live there).
        let variants = [inner.path, inner.path.hasPrefix("/private/") ? String(inner.path.dropFirst(8)) : "/private" + inner.path]
        for variant in variants where fileManager.fileExists(atPath: variant) {
            XCTAssertNotNil(checker(NeverTouchSettings(folders: [keep.path])).protection(forPath: variant), variant)
        }
        let listedOther = keep.path.hasPrefix("/private/") ? String(keep.path.dropFirst(8)) : "/private" + keep.path
        if fileManager.fileExists(atPath: listedOther) {
            XCTAssertNotNil(checker(NeverTouchSettings(folders: [listedOther])).protection(for: inner))
        }
        XCTAssertEqual(NeverTouch.normalized(keep.path + "/./sub/.."), NeverTouch.normalized(keep.path))
        // A symlink to a protected folder is protected too.
        let link = home.appendingPathComponent("Desktop/KeepLink")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: keep)
        XCTAssertNotNil(checker(NeverTouchSettings(folders: [keep.path])).protection(forPath: link.path + "/a.txt"))
    }

    func testMarkerLookupsAreCachedAndCanBeReset() throws {
        let project = try folder("Documents/Plain")
        let first = try file("Documents/Plain/a.txt")
        let never = checker()
        XCTAssertNil(never.protection(for: first))
        let cached = never.cachedFolderCount
        XCTAssertGreaterThan(cached, 0)
        for index in 0..<50 { XCTAssertNil(never.protection(for: try file("Documents/Plain/f\(index).txt"))) }
        XCTAssertEqual(never.cachedFolderCount, cached)
        // A marker added during a run is seen after a reset.
        try Data().write(to: project.appendingPathComponent("Package.swift"))
        XCTAssertNil(never.protection(for: first))
        never.resetCache()
        XCTAssertEqual(never.cachedFolderCount, 0)
        XCTAssertEqual(never.protection(for: first), .automatic(folder: path("Documents/Plain"), marker: "Package.swift"))
        XCTAssertEqual(never.discovered, [NeverTouchFound(path: path("Documents/Plain"), marker: "Package.swift")])
    }

    func testFoundFoldersAreRememberedOnce() {
        var settings = NeverTouchSettings()
        XCTAssertTrue(settings.remember([NeverTouchFound(path: "/a/b", marker: ".git")]))
        XCTAssertFalse(settings.remember([NeverTouchFound(path: "/a/b", marker: ".git")]))
        XCTAssertEqual(settings.found.count, 1)
        XCTAssertFalse(settings.isAllowed("/a/b"))
        settings.setAllowed("/a/b/", true)
        XCTAssertTrue(settings.isAllowed("/a/b"))
    }

    func testForgetMissingDropsGoneFoldersAndShowsTheMarkerThereNow() throws {
        try file("Documents/Site/CLAUDE.md")
        try folder("Documents/Plain")
        var settings = NeverTouchSettings(found: [
            NeverTouchFound(path: path("Documents/Site"), marker: ".git"),
            NeverTouchFound(path: path("Documents/Plain"), marker: ".git"),
            NeverTouchFound(path: path("Documents/Gone"), marker: ".git"),
        ])
        settings.forgetMissing()
        XCTAssertEqual(settings.found, [NeverTouchFound(path: path("Documents/Site"), marker: "CLAUDE.md")])
    }

    func testReasonLabels() {
        XCTAssertEqual(NeverTouchReason.automatic(folder: "/x", marker: ".git").label, "has .git")
        XCTAssertEqual(NeverTouchReason.listed(folder: "/x").label, "On your list")
        XCTAssertTrue(NeverTouchReason.listed(folder: "/x").blocksSorting)
        XCTAssertFalse(NeverTouchReason.automatic(folder: "/x", marker: ".obsidian").blocksSorting, "a favorite in a found vault still gets files")
    }

    func testReviewFixes() throws {
        // Case doesn't matter on a Mac disk (most are case-insensitive; skip this part on one that isn't).
        try file("Downloads/package.json")
        try file("Downloads/a.txt")
        let caseSensitive = (try? home.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames ?? false
        if !caseSensitive {
            let lower = home.path + "/downloads/a.txt"
            XCTAssertNil(checker().protection(forPath: lower, isFolder: false), "a stray package.json doesn't lock ~/downloads")
            var settings = NeverTouchSettings()
            settings.add(try folder("Documents/Keep").path)
            XCTAssertNotNil(checker(settings).protection(forPath: home.path + "/documents/keep/x.txt", isFolder: false))
        }
        // Marker names in other case still count.
        try file("Documents/Notes/claude.md")
        try file("Documents/Notes/n.txt")
        XCTAssertNotNil(checker().protection(for: home.appendingPathComponent("Documents/Notes/n.txt"), isFolder: false))
        // iCloud Drive and cloud storage roots aren't locked by a stray file.
        try file("Library/Mobile Documents/com~apple~CloudDocs/package.json")
        try file("Library/Mobile Documents/com~apple~CloudDocs/b.txt")
        XCTAssertNil(checker().protection(for: home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/b.txt"), isFolder: false))
        try file("Library/CloudStorage/Dropbox/AGENTS.md")
        try file("Library/CloudStorage/Dropbox/c.txt")
        XCTAssertNil(checker().protection(for: home.appendingPathComponent("Library/CloudStorage/Dropbox/c.txt"), isFolder: false))
        // A symlink inside a repo belongs to the repo, wherever it points.
        let repo = try folder("Documents/Repo")
        try folder("Documents/Repo/.git")
        let outside = try file("Documents/outside.txt")
        let link = repo.appendingPathComponent("link.txt")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertNotNil(checker().protection(for: link, isFolder: false))
    }

    func testAnUnreadableSavedListIsKeptNotMigratedOver() throws {
        let suite = "NeverTouchTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not json".utf8), forKey: NeverTouchSettings.key)
        defaults.set(try JSONEncoder().encode([["path": "/tmp/old"]]), forKey: NeverTouchSettings.legacyReorganizeKey)
        var loaded = NeverTouchSettings.load(from: defaults)
        XCTAssertEqual(defaults.data(forKey: NeverTouchSettings.key), Data("not json".utf8), "nothing overwritten")
        // A later save keeps the unreadable list aside instead of losing it.
        loaded.add("/tmp/new")
        loaded.save(to: defaults)
        XCTAssertEqual(defaults.data(forKey: NeverTouchSettings.unreadableKey), Data("not json".utf8))
    }

    // What a Deep Reorganize of all of Downloads walked into in 3.7.1.
    func testPythonSetupsMonoreposAndCoursePagesAreProjects() throws {
        try file("Downloads/ch22env/pyvenv.cfg")
        let venvFile = try file("Downloads/ch22env/lib/python3.14/site-packages/requests/api.py")
        try file("Downloads/cobalt-main/pnpm-workspace.yaml")
        let svelte = try file("Downloads/cobalt-main/web/src/routes/+page.svelte")
        try folder("Downloads/Job Analysis/Templates/_assets/css")
        let font = try file("Downloads/Job Analysis/Templates/_assets/webfonts/fa-solid-900.woff2")
        let never = checker()
        XCTAssertEqual(never.protection(for: venvFile), .automatic(folder: path("Downloads/ch22env"), marker: "pyvenv.cfg"))
        XCTAssertEqual(never.protection(for: svelte), .automatic(folder: path("Downloads/cobalt-main"), marker: "pnpm-workspace.yaml"))
        XCTAssertEqual(never.protection(for: font)?.folder, path("Downloads/Job Analysis/Templates"))
        // Downloads itself is never a project, whatever lands in it.
        XCTAssertNil(never.protection(for: try file("Downloads/loose.pdf")))
    }

    func testAWebsiteFolderIsProtectedEvenWithItsPageRenamed() throws {
        try file("Downloads/site/Echo App Studio - Website.html")
        let logo = try file("Downloads/site/assets/mark.svg")
        try file("Downloads/page/Echo App Studio styles.css")
        let woff = try file("Downloads/page/fonts/Inter.woff2")
        let never = checker()
        XCTAssertEqual(never.protection(for: logo), .automatic(folder: path("Downloads/site"), marker: NeverTouch.webMarker))
        XCTAssertEqual(never.protection(for: woff)?.label, "has web page files")
        // A page next to a file (not a folder) called "images", or a folder of pictures with no page, isn't a website.
        try file("Downloads/notes/saved.html")
        try file("Downloads/notes/images")
        try folder("Downloads/photos/images")
        XCTAssertNil(never.protection(for: try file("Downloads/notes/report.pdf")))
        XCTAssertNil(never.protection(for: try file("Downloads/photos/images/beach.jpg")))
    }

    func testCodeSettingsFontsAndReadmesKeepTheirNames() {
        for name in ["package.json", "+page.svelte", "api.ts", "proxy.js", "pyvenv.cfg", "md.cpython-314.pyc", "styles.css",
                     "fa-solid-900.woff2", "README.md", "LICENSE", "index.html", "Makefile", "license-mit.txt", "main.swift"] {
            XCTAssertTrue(KeepsItsName.applies(to: name), name)
        }
        for name in ["isec_a_00410.pdf", "IMG_9615.HEIC", "R47165.2.md", "Untitled 3.docx", "brand.zip", "saved page.html",
                     "logo.svg", "notes.txt", "indexing notes.pdf"] {
            XCTAssertFalse(KeepsItsName.applies(to: name), name)
        }
    }

    // A saved course: pages that link to each other by name and to a banner beside them.
    func testSavedPagesThatLinkToEachOtherAreProtected() throws {
        let course = "Downloads/BUS 200 (2026 Summer)"
        try write(course + "/Table of Contents.html",
                  ##"<a href="Key%20Terms.html">Key terms</a> <img src='./umsOffice365Banner.png'> <a href="https://d2l.example.edu/x">D2L</a>"##)
        try write(course + "/Key Terms.html", "<p>Flip cards</p>")
        let banner = try file(course + "/umsOffice365Banner.png")
        let never = checker()
        XCTAssertEqual(never.protection(for: banner), .automatic(folder: path(course), marker: NeverTouch.linkedPagesMarker))
        XCTAssertEqual(never.protection(for: home.appendingPathComponent(course), isFolder: true)?.label, "has linked web pages")
    }

    func testSavedPagesThatOnlyLinkOutCanStillBeTidied() throws {
        // Gemini or ChatGPT exports: each page stands alone, its links go to the web or to itself.
        try write("Downloads/Gemini/gemini-code-1.html", ##"<a href="https://gemini.google.com">Gemini</a> <a href="#top">Top</a>"##)
        try write("Downloads/Gemini/gemini-code-2.html", ##"<script src="https://cdn.example.com/x.js"></script> <a href="gemini-code-2.html">this</a>"##)
        try write("Downloads/Gemini/gemini-code-3.html", ##"<a href="../Other/page.html">elsewhere</a> <a href="mailto:a@b.c">mail</a>"##)
        XCTAssertNil(checker().protection(for: try file("Downloads/Gemini/notes.pdf")))
    }

    func testLinkTargets() {
        let html = ##"<a HREF = "Key%20Terms.html#q1">x</a><img src="images/logo.png"><a href='./b.htm?x=1'>b</a><a href="/root.html">r</a><a href="data:x">d</a>"##
        XCTAssertEqual(NeverTouch.linkTargets(in: html), ["key terms.html", "images", "b.htm"])
    }

    private func write(_ relative: String, _ text: String) throws {
        let url = home.appendingPathComponent(relative)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    // What the 3.7.3 run on Documents renamed: test data next to its generator, and a Codex task's work folder.
    func testFoldersWithCodeOrAScriptsFolderAreProjects() throws {
        try write("Documents/cascade-pest-wildlife/scripts/generate_cascade.py", "open('input/Square_Transactions_2020_2022.csv')")
        let data = try file("Documents/cascade-pest-wildlife/input/Square_Transactions_2020_2022.csv")
        try write("Documents/Codex/2026-11-10/tiktok/work/render.py", "frames = ['f0.jpg', 'f20.jpg']")
        let frame = try file("Documents/Codex/2026-11-10/tiktok/work/f0.jpg")
        let output = try file("Documents/Codex/2026-11-10/tiktok/outputs/final.mp4")
        let never = checker()
        XCTAssertEqual(never.protection(for: data), .automatic(folder: path("Documents/cascade-pest-wildlife"), marker: "scripts"))
        XCTAssertEqual(never.protection(for: frame), .automatic(folder: path("Documents/Codex/2026-11-10/tiktok/work"), marker: NeverTouch.codeMarker))
        XCTAssertNil(never.protection(for: output), "a finished render beside the work folder can still get a name")
        // A scripts folder with no code in it, and a loose script in Documents itself, protect nothing.
        try file("Documents/Talk/scripts/opening lines.txt")
        XCTAssertNil(never.protection(for: try file("Documents/Talk/notes.pdf")))
        try write("Documents/rename.py", "print('hi')")
        XCTAssertNil(never.protection(for: try file("Documents/report.pdf")))
    }

    func testBuildCachesKeepTheirNames() {
        for name in ["Darwin-3GWKO0H5V25VH.swiftmodule", "Foundation-ABC.pcm", "module.modulemap", "main.d", "analysis.ipynb"] {
            XCTAssertTrue(KeepsItsName.applies(to: name), name)
        }
    }
}
