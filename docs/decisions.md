# Decisions

## Native macOS and local-only behavior

- Use Swift and SwiftUI, with AppKit for menu-bar integration and other native APIs. Target macOS 26 and newer; the app shows a Dock icon only while its main window is open.
- The menu-bar panel stays open until the person closes it (×, Esc or the menu-bar icon), so picking files up in Finder doesn't close it. Files can also be dropped on the menu-bar icon.
- Runtime file handling, preferences, learning, metadata and content inspection stay on the Mac. No analytics. GitHub is used only for authorized source, CI, and app releases—not personal files. From 2.5.0 the app also asks GitHub whether a newer version of itself exists (Sparkle); that request carries no file information. The one exception to local-only is the optional Claude provider below, which is off by default.
- Apple Intelligence uses only `SystemLanguageModel.default` (on-device), never Private Cloud Compute. Reading inside files (PDF/document text, Vision text recognition and image classification, download source) is on by default and can be turned off; long digit runs are hidden from the model.
- Reversed from 3.6: Claude (Anthropic API) is an optional second model, off by default. When the person turns it on and saves an API key, it answers the same questions Apple Intelligence did: naming and filing files, Learn From Its Files, folder notes, new-folder ideas and Find's search wording. It sees the same facts the on-device model saw (file name and kind, up to 1,500 characters of text and speech with long numbers hidden (5+ digits in a row, or 9+ digits split by spaces, dashes, dots or brackets), names, image labels, page count and language, the download website, a picture when the text isn't enough (for Claude this applies to screenshots and photos too, since numbers in a picture can't be hidden), folder names and notes, names of similar files filed before), and it only suggests: the same `ModelDecisionCheck` and confidence bar decide, and everything keeps its Undo.
- Claude costs the person money per call, so: the preview pane's "What it is" line always comes from Apple Intelligence when it's available (free, on the Mac), and Claude is asked there only on a Mac without Apple Intelligence, when the person clicks Ask; Claude's answers are kept for the session by file (disk and file number, size, last change), question, model and effort, so rescans, repeat Check Folder runs and a moved file aren't billed twice (Ask Again forgets them); names offered after a move are asked one file at a time; Deep Reorganize says each file is a billed request before it starts. A timed-out call falls back for that file only (a long think isn't "offline"), and when macOS reports the network is back, an "unreachable" pause ends and the next file tests Claude. On a Mac where Apple Intelligence can't answer, Deep Reorganize pauses and Check Folder stops when Claude pauses, instead of passing over the rest.
- The key lives in the Keychain only (this device, not synced), never in UserDefaults, logs or the repo.
- Models are never hardcoded. The list comes from `GET /v1/models`, is cached on disk and refreshed at launch. "Latest <line>" resolves to the newest active model in that line; a pinned model stays pinned. If the list can't load, the cached one is used and the app says so. The app never substitutes another model, never escalates effort and never retries; whatever is picked is sent as-is. Effort defaults to low, and the picker shows only the levels the model reports.
- When Claude can't answer (out of credits, bad key, unreachable, overloaded, rate limited), that file goes to Apple Intelligence and Claude pauses quietly, with one status line and Try Again, no per-file alerts. It tries again on the next launch, or as a single test call after 1 hour (credits) or 10 minutes (network). A refusal, a cut-off answer, or one rejected request sends only that file to Apple; three rejected requests in a row pause Claude until the person acts.
- Each answer records which model and effort produced it and whether text or a picture went to Anthropic, shown in the preview pane and Activity. Files inside Never Touch folders are never sent to Claude, even for What Is This?.

## Never Touch

- One protection list that every automatic feature respects: Deep Reorganize, Clean Up, Tidy This Folder, Check This Folder, watched folders, Shortcuts and Finder sorting, Files suggestions and Learn From Its Files. Nothing inside a protected folder is renamed, moved, suggested, or read for a model by itself, and protected folders are never picked as places to move files into.
- Folders are protected automatically when they directly hold `.git` (folder or file), `.obsidian`, `AGENTS.md`, `CLAUDE.md`, `Package.swift`, `package.json`, or an `.xcodeproj`/`.xcworkspace`, because tools depend on where those files are. The home folder and its Desktop, Documents, Downloads, Movies, Music and Pictures are never protected automatically, so a stray downloaded `package.json` can't lock a whole standard folder. Allow Anyway lifts automatic protection from one folder.
- Moving or renaming by hand and Undo still work inside protected folders. The old Deep Reorganize skip list was merged into Never Touch.
- A favorite inside a project EchoNyla found by itself (git repo, Obsidian vault) still receives new files: the person chose it as a destination. What's already in it is never renamed, moved out, checked or sent to Claude, and a file sorted into it isn't renamed afterwards. A favorite inside a folder on the person's own Never Touch list gets nothing by itself.

## Approval and file safety

- Files the app is sure about are moved automatically into existing favorite folders (setting, on by default): rule matches, macOS screenshots, learned patterns (3+ distinct examples), and Apple Intelligence answers marked high confidence that are backed by contents or download source (or agree with a local hint). Each automatic move is listed in Activity with Undo, and announced by a notification for watched folders.
- Everything else is a suggestion. Renaming files, creating folders, and moving an eligible installer to Trash always require the user's explicit approval.
- Watched folders (Downloads, Desktop, chosen folders): only files that arrive after watching starts and have stopped changing for 20 seconds; partial downloads, hidden files and installers are never moved automatically.
- Never permanently delete files or empty Trash. Trash suggestions are a separate, unchecked review list, restricted to `.dmg` installers in Downloads whose matching `.app` is installed directly in `/Applications`.
- Undo restores moved files. It removes a newly created folder only when the app created it and that folder is empty.

## Suggestions and grouping

- Enforce a user's rule exactly, especially file-type conditions; a rule-constrained folder does not receive unrelated fallback suggestions.
- Prefer specific evidence over broad similarity. Screenshot identification uses macOS screen-capture metadata, with a `Screenshot… .png` filename as backup. Include a short reason for each suggestion; show no destination when confidence is weak.
- Learning needs repeated, distinct examples with a meaningful shared subject; only the person's own moves and approvals are learned, never the model's automatic moves. AI cannot override rules, choose a folder reserved by a rule, or send data off-device; answers that don't name exactly one existing folder are dropped.
- Favorite folders are specific save targets, not broad categories. Apple Intelligence may only choose a folder the person described with a "What goes here" note, must match that note (topic similarity is not enough), and its folder is kept only when it answers with high confidence; guesses are not shown. Folders without a note get files only from drag and drop, rules and the person's own learned moves.
- Suggest new folders only for files about one specific, named thing (a client, trip, class project or event), with a configurable minimum of four related files by default—never broad categories such as school, finance, research or documents, and not generic file types or dates alone. Apple Intelligence's group proposals are off by default and need at least four files. Let the user edit the name and approve before creating the folder.
- In Clean Up, only sure local matches (rules, screenshots, learned patterns) start checked; wording-only matches are shown as unchecked guesses.

## Build and distribution

- Use a standard macOS GitHub Actions runner to run tests, build the native `.app`, validate the exact extracted ZIP, and smoke-launch it. CI output is the source artifact for releases.
- README screenshots are real captures supplied by the maintainer and added in a docs change.
- Attach the tested ZIP and checksum sidecar to a versioned GitHub Release, then verify the public download against the CI checksum. An Actions artifact or successful compile alone is not the final user handoff.

## Name

- The app was called Quick Drop Zone until 2.5.2 and Levant from 2.6.0 to 2.8.0. Since 3.0.0 it is **EchoNyla**, a clean break: new bundle ID (`com.echoapps.echonyla`), Swift modules (`EchoNylaCore`, `EchoNylaApp`), executable, ZIP name, update address and `EchoNyla.*` settings keys. Nothing is carried over from Levant (only one person used it); the old Quick Drop Zone → Levant move was removed. The workflow name "macOS CI" and the check name `Test and package on macOS 26` stay as they were.

## Look and skins

- Skins change colors and the icon only; they never change how files are found, filed or renamed. EchoNyla has Verbyn's six skins with exactly Verbyn's colours: Signature (the default: Echo App Studio's black, charcoal and silver), Sky, Green, Turquoise, Bordeaux and Wisteria, each with a light and a dark version. Light or dark follows the Mac by default, or is always light or always dark.
- The palettes and the choice logic live in `EchoNylaCore` (`Skins.swift`) and are unit-tested, including readable contrast in every skin (Signature at 7:1 or better). The icon is a silver page dropping into a silver tray on Verbyn's black tile, drawn with the skin icons by `Scripts/make-icon-art.py`. Signature is the app's built-in icon; the app puts the skin's icon on itself in Finder and the Dock (`FinderIcon.swift`), and an update brings back the Signature icon until the next launch.
- The Apple Intelligence mark keeps the artwork's loops (`Resources/IntelligenceLoops.png`, cut from `IntelligenceMark.png` by `Scripts/make-intelligence-mask.py`) and draws them in the skin's colours.
- File type icons come from vscode-icons (CC BY-SA 4.0, credited in Acknowledgements). Mac file types (Pages, Numbers, Keynote, Mail, Calendar, Contacts, apps, ICNS, PLIST, aliases) are never copied into the app: they are drawn with macOS's own artwork at run time. Unknown types show their letters on macOS's blank page.
