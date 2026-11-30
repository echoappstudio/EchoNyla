<p align="center">
  <img src="docs/images/echonyla-icon.png" width="88" alt="EchoNyla app icon">
</p>

<h1 align="center">EchoNyla</h1>

<p align="center">Files that sort themselves. A menu-bar file organizer with Apple Intelligence, running entirely on your Mac.</p>

<p align="center"><a href="https://github.com/echoappstudio/EchoNyla/releases/latest"><strong>Download the latest release</strong></a> · macOS 26+ · Apple Silicon</p>

<p align="center">
  <a href="https://github.com/echoappstudio/EchoNyla/releases/latest"><img src="https://img.shields.io/github/v/release/echoappstudio/EchoNyla?display_name=tag" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black?logo=apple" alt="macOS 26 or later">
  <a href="https://github.com/echoappstudio/EchoNyla/actions/workflows/macos-ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/echoappstudio/EchoNyla/macos-ci.yml?branch=main&amp;label=macOS%20CI" alt="macOS CI status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT License"></a>
</p>

## Features

- **Drop a file on a folder.** The menu-bar panel shows your favorite folders as tiles: drop a file on one and it goes straight there, with Undo. Drop it below the tiles, or on the menu-bar icon, and EchoNyla sorts it for you. The panel stays open until you close it, so you can pick files up in Finder without it disappearing.
- **Set up in a minute.** EchoNyla suggests favorite folders from the ones you already use in Documents and on the Desktop, each with a note saying what goes there, drafted by Apple Intelligence. Nothing is added until you tick it.
- **Files it's sure about are filed right away**, with Undo: your rules, macOS screenshots, patterns learned from your own moves, and Apple Intelligence when it's certain and backed by what's inside the file. Everything else waits for one click.
- **Apple Intelligence understands your files** on this Mac: text in PDFs and documents, text and objects in screenshots and photos, the people, places and companies they name, the first minute of voice memos and videos, and the website a download came from. On macOS 27 it also looks at a picture of screenshots, photos, scans and documents.
- **You decide which folders it may use.** Give a favorite folder a short note saying what goes there (“Chase statement CSV exports only”), and Apple Intelligence suggests it only for files that plainly match. Folders without a note stay yours: drag and drop, rules and your own moves only.
- **Watches Downloads, Desktop and folders you choose.** New files are handled once they've finished downloading, with a notification to Undo or Move. Files that were already there are never touched. When you move a new file into a favorite folder yourself in Finder, EchoNyla learns from that too.
- **Clearer names.** `document (3).pdf` can become `2026-10 Lease renewal.pdf`. A name it's sure about (75% or more, built from what's in the file) is checked for you, and applied by itself when the old name said nothing, like `IMG_4821`. Names it's less sure about are listed with their own Approve All.
- **Deep Reorganize and folder checks.** Apple Intelligence goes through whole folders, names files and moves the sure ones into your folders; it checks a folder for files that don't belong, and learns what goes in a folder from the files already there. Files it already named are skipped next time. Every new name is listed old → new, including the ones it isn't sure about, and exact copies (checked byte for byte) go to the Trash by themselves unless you turn that off. Every batch has Undo All.
- **Clean up any folder.** Pick Downloads, Desktop, Documents or any other folder from one menu; the main button cleans it and EchoNyla remembers it. Loose files are sorted into Sure, Guesses and No idea, with one button for every sure move, and any file can go to any folder. Approve new folders for files about one specific thing (a client, a trip, a class project), and move clutter to Trash: installers of apps you already have, exact copies, very large files and files nobody opened in a year. Apple Intelligence's new-folder ideas are off until you turn them on. A quiet weekly reminder in the panel says when Downloads is filling up.
- **Claude, if you want it.** Pick Claude instead of Apple Intelligence in Settings and add your Anthropic API key. Choose Latest Haiku, Sonnet or Opus (new models show up on their own) or pin one, and pick how hard it thinks. If your credits run out or the network drops, it quietly goes back to Apple Intelligence.
- **Never Touch.** Folders on your Never Touch list, and project folders like git repositories and Obsidian vaults, are never renamed, moved or sorted by themselves. Moving files by hand still works, and a favorite folder you added inside a project (say, a folder in your Obsidian vault) still gets new files sorted into it.
- **Find files in plain words**, like “the PDF from the dentist last month”, using the same index as Finder search.
- **What is this file?** A one-line summary of any file.
- **Files: a Finder you can talk to.** Browse your Mac with places, a list or icons, Back and Forward, a path bar, dragging, renaming, new folders and Trash with Undo. EchoNyla adds what Finder can't: where each file belongs (with a Move button), clearer names in grey, flags for exact copies, used installers, large and untouched files, grouping by what files are (receipts, screenshots, recordings…), search in plain words inside the folder you're in, folder sizes, two folders side by side, and the 1 to 9 keys to send files to your most-used folders.
- **A preview pane on every page.** Click a file anywhere to see it on the right: a big picture, what Apple Intelligence says it is, the people and places in it, the first words of a recording, its details and its history (what EchoNyla did to it, with Undo). Space or a firm press opens Quick Look, a double-click opens the file, and resting the pointer shows a small card about it.
- **Activity** lists everything that moved, was renamed or is waiting for you, grouped by day. Everything can be undone; nothing is ever permanently deleted, and only you can empty the Trash.
- **File type icons.** Every file shows what it is: Word, PDF, Photoshop, MP3 and over a hundred more. Pages, Keynote and other Mac types use macOS's own pictures; unknown types show their letters.
- **Signature look with six skins**: Echo App Studio's black and silver by default, light or dark with your Mac, plus Sky, Green, Turquoise, Bordeaux and Wisteria, each light and dark. The app icon in the Dock and Finder follows the skin. A sidebar for Activity, Files, Clean Up, Deep Reorganize, Find, Folders & Rules and Settings (⌘1 to ⌘7).

## Install

1. Download the ZIP from the latest release and unzip it.
2. Move **EchoNyla.app** into **/Applications**, then open it. It is signed and notarized by Apple.
3. EchoNyla updates itself: it checks for a new version when it starts and every hour, and installs it once no file is waiting to be filed. **Check for Updates…** is in the panel's menu, and **Settings → Updates** has the options.
4. Allow access to Downloads and Desktop when macOS asks (for watching), and allow notifications if you want Undo and Move buttons on them.
5. For the Apple Intelligence features, turn on **System Settings → Apple Intelligence & Siri**. Everything else works without it.

To get started, open **Folders & Rules → Suggest Folders…** (or the card on Activity) and tick the folders EchoNyla may file into. To let Apple Intelligence suggest a folder, give it a note saying what goes there.

## How it decides

1. **Your rules** always win. A folder used by a rule only receives files that match one of its rules.
2. **macOS screenshots** go to a folder named Screenshots.
3. **Patterns you taught it**: after three or more of your own moves share a subject, similar files follow. Moves count whether you click Move, drop a file on a folder tile, or move a new file in Finder.
4. **Apple Intelligence** looks at the file and picks one of the folders you described, or none. Its answer is checked: it can only choose a favorite folder that has a note, never one reserved by a rule, and only when it's sure. Guesses are dropped. It moves a file by itself only when the file's contents or download source back it up; otherwise it suggests.

Partial downloads, hidden files and installers are never moved automatically.

## Privacy

By default everything happens on your Mac. EchoNyla has no analytics. Apple Intelligence runs with Apple's on-device model only, never a cloud service, and long numbers such as account and card numbers are hidden from it. Reading inside files can be turned off in Settings, and so can Apple Intelligence; the app keeps working either way. The only thing sent online is the check for a new version of itself, with GitHub.

**If you turn on Claude.** Claude is an optional model from Anthropic, off unless you choose it in Settings and add your own API key. While it's on, EchoNyla sends Anthropic what the on-device model would have seen for each file it asks about: the file name and kind, up to 1,500 characters of its text and of any speech in it (long numbers still hidden, including ones written with spaces or dashes), names found in it, objects macOS recognizes in it, its page count and language, the website it was downloaded from, a picture of it when the text isn't enough (screenshots whose words were read go as text only), your folder names and notes, and the names of similar files you filed before. Folder notes send file names and short descriptions of the files, new-folder ideas send file names with a short bit of each file's text, and what you type in Find is sent too. The file itself is never uploaded. In Files, the preview pane's "What it is" line still comes from Apple Intelligence on your Mac (Claude is asked there only on a Mac without Apple Intelligence, and only when you click Ask), and a file Claude already answered about this session isn't sent again. Your key is kept in the Keychain on this Mac only. Each file's history shows which model answered and what was sent. Files in Never Touch folders are never sent. If Claude can't be reached or your credits run out, EchoNyla quietly goes back to Apple Intelligence.

<details>
<summary>Build and test</summary>

Requires Xcode 27 (the macOS 27 SDK). The app itself runs on macOS 26 and later.

```sh
swift test
bash Scripts/package-app.sh
bash Scripts/smoke-test.sh
```

</details>

## License

MIT. See [LICENSE](LICENSE). The file type icons in `Resources/FileTypes` come from [vscode-icons](https://github.com/vscode-icons/vscode-icons) and are licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/); branded icons keep their owners' license.
