<p align="center">
  <img src="docs/icon.png" width="128" alt="Mewshelf icon: a white cat leaning into a black tile">
</p>

<h1 align="center">Mewshelf</h1>

<p align="center">
  A small, quiet bookmark manager for the Mac.<br>
  Your links stay on your computer. A cat looks after the shelf.
</p>

<p align="center">
  <a href="https://github.com/samurinmidjorney/mewshelf/releases/latest"><b>Download for macOS 26</b></a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/all-dark.png">
  <img src="docs/all-light.png" alt="Mewshelf window with a grid of saved pages">
</picture>

*Mew* is what a cat says, *shelf* is where the pages go. Up to 0.8.1 the app was called Polka: your library, settings and keys move over by themselves.

## What it does

**Save**
- One click in Chrome, Safari and other browsers: pick a folder or make a new one, then save. Or paste or drop a link into the window.
- Every page gets a screenshot, its text and an offline PDF copy, so it survives when the site does not.
- Brings in bookmarks from Chrome, Safari and X, or from any browser through a bookmark file (HTML, CSV, JSON).

**Sort**
- A model of your choice writes a short description and suggests tags and a folder. Tags and folders are added only when you agree.
- Folders inside folders, with descriptions, colours and more than 5,000 icons. Drag them into any order. One bookmark can live in several folders.
- Smart folders collect bookmarks by rules: tag, site, text, date, unread and more.
- Similar tags can be merged in one go.
- Tell the chat what to do: create folders, sort bookmarks, change tags, set a reminder, delete. It shows the list first and waits for your yes.

**Find**
- Search looks through titles, notes, highlights and the full text of saved pages.
- Ask a question in plain words and get an answer with the bookmarks it came from.
- Keep talking: “what is this site?”, “find the install link on it”. The chat remembers what you are talking about.
- Get links, pictures, videos, files and install commands from a saved site as cards under the answer.
- Ask it to check a saved site: Mewshelf opens the page again and answers only from what it says. If the answer is on another page of the same site, it looks there and tells you where. It never leaves the site.
- Ask about the whole library or choose one folder right in the input line. Chats are kept in a history you can search, rename and delete.
- Say it instead of typing: press the microphone in the chat. Speech is recognised on your Mac in English, Russian, Ukrainian and Chinese.
- Forgotten bookmarks come back a few at a time. Dead links are found for you.

**And also**
- Notes, highlights, reminders and an unread list.
- Two way sync with Chrome bookmarks. Safari bookmarks and the Reading List are read every five minutes.
- Locked folders: links, page text and screenshots are encrypted with a password only you know. It can't be reset, and after five wrong passwords in a row the folder deletes itself with everything in it.
- An MCP server, so Claude, Codex and other agents can search your bookmarks.
- Light and dark themes. English, Español, Deutsch, Français, Srpski, Українська, 简体中文, Русский.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/chat-dark.png">
  <img src="docs/chat-light.png" alt="Chat history next to an answer with links and a command found on a saved site">
</picture>

## Install

1. Download the `.dmg` file from [Releases](https://github.com/samurinmidjorney/mewshelf/releases/latest) and drag Mewshelf to Applications.
2. Open it. macOS will say that it cannot check the app: Mewshelf is not signed with a paid Apple developer account.
3. Go to **System Settings → Privacy & Security**, scroll down and press **Open Anyway**. You only do this once.

Needs macOS 26 or later. Works on Apple silicon and Intel.

### Browser extension

The extension comes with the app. Open **Settings → Browsers** in Mewshelf, then:

- **Chrome, Edge, Brave, Arc, Opera, Vivaldi.** Press **Install…** and follow the three steps. The same folder works in all of them.
- **Safari.** Press **Turn On…** and follow the steps. Mewshelf has no paid Apple signature, so Safari asks you to allow unsigned extensions again every time it restarts.
- **Firefox and everything else.** Press **Open…** next to **Button for any browser** and drag the button to the bookmarks bar. There is nothing to install.

Click the cat in the toolbar, choose a folder and press **Save**. To keep a passage, select it, right-click and choose **Save selection to Mewshelf**: the whole page is saved, with the passage as a highlight. Right-click a link to save the page it leads to.

## Models

Mewshelf works without any model. If you want tags, descriptions and answers, pick one in Settings:

| Where it runs | Options |
|---|---|
| On your Mac | Ollama, LM Studio |
| Through an app you already use | Codex CLI, Antigravity CLI |
| Through an API key | Claude, OpenAI, Gemini, OpenRouter, DeepSeek, OpenCode, or any compatible address |

## Privacy

- No account, no analytics, no server of ours. What the browser extension reads and when is in [PRIVACY.md](PRIVACY.md).
- Bookmarks, screenshots and copies are kept in `~/Library/Application Support/Mewshelf`, in a plain SQLite database and ordinary files.
- API keys are kept in the macOS Keychain.
- Mewshelf goes online to open the pages you save, check links and talk to the model you picked. With a local model, your library stays on your Mac.
- Dictation works on your Mac. The recording lives in memory until you finish speaking and is never saved or sent. The speech model for your languages, about 40 MB for one, is downloaded from GitHub the first time you use it.
- Locked folders are never shown to models, agents or browsers. Bookmarks you lock also leave Chrome if the two are kept in sync.
- Locked folders use AES-256-GCM with a key derived from your password (PBKDF2-SHA512, one million rounds). The folder's name stays readable, and Mewshelf removes what it locked from its own older backups. Copies made outside Mewshelf, such as Time Machine, still hold what was there before you locked the folder.

## Build it yourself

You need Xcode 26, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and [Rust](https://rustup.rs) for the speech library.

```bash
brew install xcodegen
sh Tools/build.sh     # builds the app and runs the tests
sh Tools/release.sh   # makes the disk image in build/
sh Tools/store.sh     # packs the extension for the Chrome Web Store
```

The app is written in Swift 6 and SwiftUI. The only third party code is [TinyASR](https://github.com/dkaraush/tinyasr), the speech library in `Vendor`. Comments in the code are in Russian.

| Folder | What is inside |
|---|---|
| `App/Core` | Models, database, search, rules, imports |
| `App/Services` | Library, page capture, models, browser sync, MCP server |
| `App/Views` | Interface and the cat |
| `ChromeExtension` | The extension for all browsers, plain JavaScript |
| `Safari` | A thin wrapper that lets Safari see the same extension |
| `Vendor` | TinyASR, speech recognition in Rust, unchanged |
| `Tests` | Tests for everything except the views |

## Feedback

Ideas, wishes and bug reports are welcome: write to [polka@samurin.anonaddy.me](mailto:polka@samurin.anonaddy.me) or open an issue.

## Licence

Mewshelf's own code is [MIT](LICENSE) © Samurin Roman.

Dictation uses [TinyASR](https://github.com/dkaraush/tinyasr) by dkaraush under the [GPL-3.0](Vendor/tinyasr/LICENSE), so the built app as a whole is distributed under the terms of the GPL-3.0. Pauses in speech are found by [Silero VAD](https://github.com/snakers4/silero-vad), MIT.

Icons by [Tabler Icons](https://tabler.io/icons), MIT. The websites in the pictures are invented.
