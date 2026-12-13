<p align="center">
  <b>English</b> · <a href="README.md">简体中文</a>
</p>

<p align="center">
  <a href="../../releases/latest">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-en-dark.png">
      <img alt="Polyfork: every layer, editable by AI. An AI-native, local cover editor for macOS" src="docs/images/hero-en-light.png" width="100%">
    </picture>
  </a>
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download for Mac</b></a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="docs/COMMANDS.md">Commands</a> ·
  <a href="docs/ARCHITECTURE.md">Architecture</a>
</p>

<p align="center">
  <a href="../../releases/latest"><img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-1F1E1B?logo=apple"></a>
  <a href="LICENSE"><img alt="Apache 2.0" src="https://img.shields.io/badge/license-Apache%202.0-3B7BF0"></a>
  <a href="../../releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/jeffCancns/polyfork?color=E5533B&label=release"></a>
</p>

**Polyfork is an AI-native, local cover editor.** A design is made of layers, and every action in the app is a command:
drag things around yourself, or let an AI agent such as Claude Code or Codex edit any layer from the command line.
You both work on the same document, with the same undo stack.

## Why Polyfork

Most "AI image" tools generate one flat picture, so changing a single word means starting over. Polyfork works the other way round:

- **A design is layers, not a picture.** Text, images, shapes and the background are separate layers. The AI changes the one you asked about and leaves the rest alone.
- **Anything the app can do, the AI can do.** Moving, aligning, changing fonts or colors, exporting: every click runs the same command
  the AI calls through the CLI or the HTTP API. No browser automation involved.
- **You and the AI edit one document.** Every step the AI takes shows up live in front of you. ⌘Z undoes the AI's last batch of changes, and the other way round.
- **Everything stays local.** Designs, assets and fonts live on your Mac. The AI is the Claude Code, Codex or Gemini you are already signed in to.
- **A native Mac app.** Windows, menus, sidebar and settings are SwiftUI; the canvas uses the same renderer as export, so what you see is what you get.

## Install

1. Download the `.dmg` from [Releases](../../releases/latest). Requires macOS 15 or later on an Apple silicon Mac.
2. Open it and drag **Polyfork** into Applications.
3. The app is not notarized yet, so the first launch says Apple can't verify the developer. Click Done, open
   **System Settings › Privacy & Security**, find Polyfork near the bottom and click **Open Anyway**. After that it opens normally.

## Quick start

1. On first launch, follow the prompts to install the **command-line tool** and the **agent skill** (two clicks; also in the menu later).
2. Start a new Claude Code or Codex session and say:
   > Make a cover titled "Weekend Camping", fresh and bright colors.
3. The agent creates the design, lays it out and renders it, and you watch each step in Polyfork. Follow up with "make the title bigger" or "swap the photo".

To point the agent at the design you are looking at, click the 🔗 button at the top left of the editor and paste the link to the agent: it then knows the design and the board.

## Edit with comments, inside the app

Don't want to switch to a terminal? Drag a box on the canvas and write a note, such as "the text covers the face, move it to the top right".
Polyfork asks the AI on your Mac (Codex, Claude Code or Gemini, chosen in the comments panel) to make the change, and it replies in the comment when done.

## Features

| | |
|---|---|
| **Platform sizes** | Douyin, Xiaohongshu (3:4 and square), Bilibili, WeChat Channels, WeChat article cover, YouTube, TikTok, Instagram, or any custom size |
| **Layers** | Text (fonts, stroke, shadow, gradient, curved text), images (crop, fit), shapes; group, align, distribute, lock, hide |
| **Boards** | Several versions of a cover in one design; duplicate a board for a variant, preview how each platform will show it |
| **Asset library** | Portraits, backgrounds, app logos and decorations by category; portraits can carry notes on where the person and the title should go, and the AI follows them |
| **Templates** | Save covers you like as templates, apply them in one click or hand them to the AI as reference |
| **Palettes** | Extract palettes from images, save them, apply one to the whole design |
| **Background removal** | Built-in macOS subject lifting out of the box; uses rembg automatically when installed, for finer hair edges |
| **Fonts** | Add your own fonts in Settings › Fonts, including CJK fonts |
| **Export** | PNG or JPG, only the selected layers, or every board at once |
| **Interface** | English and Chinese, follows the system light and dark appearance |

## The interface for AI

The `polyfork` CLI installed by the app is all the AI needs. A few examples:

```bash
polyfork new "Weekend Camping" --preset xhs-3-4      # new Xiaohongshu 3:4 design
polyfork lib ls -c 人像 -q smiling                   # find a portrait (category 人像) in the library
polyfork -p "Weekend Camping" exec --file cover.json  # lay out the whole cover in one batch (one undo step)
polyfork -p "Weekend Camping" render -o cover.png     # render to check the result
polyfork -p "Weekend Camping" render --all-boards --format jpg -o covers.zip
polyfork schema                                       # every command and its parameters
```

- [Command reference](docs/COMMANDS.md): every command and parameter
- [HTTP API](docs/API.md): call the server directly instead of the CLI
- [Architecture](docs/ARCHITECTURE.md): why it is built this way, and what is safe to change
- [Agent skill](skills/polyfork/SKILL.md): teaches the AI how to make covers with Polyfork

The docs are written in Chinese.

## Build from source

Requires **Go 1.26+**, **Node 20+** and **pnpm**; the Mac app also needs **Xcode 16+** and **xcodegen** (`brew install xcodegen`).

```bash
./start.sh            # build and start the server, open http://127.0.0.1:7789
./start.sh app        # build the Mac app → mac/build/Polyfork.app
./start.sh dmg        # package a DMG → mac/build/Polyfork.dmg
./start.sh skill      # install the polyfork command and the skill for Claude Code / Codex / Hermes
./start.sh dev        # development: Go server + Vite hot reload
./start.sh test       # go vet, go test, front-end type check and tests
```

The server and the web editor also run on Linux (without the native app).

### Layout

```
cmd/        entry points for the CLI and the server
internal/   Go server: document model and commands, HTTP API, storage, rendering, AI edits
web/        web editor (React + CanvasKit); server-side rendering uses the same renderer
mac/        native macOS app (SwiftUI + WKWebView)
skills/     skill for AI agents
docs/       command, API and architecture docs, brand assets
tools/      helper tools
```

## FAQ

- **Port**: 7789 by default; if it is taken, a free port is picked and the `polyfork` command finds it. To insist on a port, run
  `./start.sh --port 7790` (it fails instead of switching if the port is busy).
- **Where is my data**: the Mac app keeps designs, assets and fonts in `~/Library/Application Support/polyfork`; running from source uses `data/` in the repo (ignored by git).
  When upgrading from davinci, Polyfork moves `~/Library/Application Support/davinci` over on first launch, so nothing is lost
  (if DaVinci is still running, you are asked to quit it first).
- **CJK text shows as boxes (Linux)**: minimal Linux installs need CJK fonts, for example `sudo apt install fonts-noto-cjk`.
- **Finer background removal**: install [rembg](https://github.com/danielgatis/rembg) with BiRefNet as the backend and Polyfork uses it automatically.
  You can simply ask your agent: "install rembg and use BiRefNet as the backend".

## License

Polyfork is a modified version of [davinci](https://github.com/ChrisZou/davinci). Changes include the rename, the native macOS client and the new icon; see [NOTICE](NOTICE).

Released under the [Apache License 2.0](LICENSE).
