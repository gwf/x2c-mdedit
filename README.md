# MDEdit

A Markdown editor that formats as you type, written in x2c. The same source builds three things:

- **A WebAssembly app** that runs in the browser. [Try it on flake.org](https://flake.org/apps/mdedit/).
- **A native app** for macOS and Linux that edits Markdown files in your own folders.
- **An x2c component**, the [`md_edit` package](packages/md_edit/README.md), that embeds the editor in any x2cui program. [`embed/`](embed/README.md) shows a minimal host.

The file underneath always stays plain Markdown. The app adds a sidebar for notes and folders, Find, and a Source view of the Markdown itself.

**Download MDEdit** · [Mac (Apple Silicon ZIP)](https://flake.org/downloads/mdedit/mdedit-macos-arm64.zip) · [Linux (Ubuntu 24.04 x86-64 DEB)](https://flake.org/downloads/mdedit/mdedit-linux-amd64.deb)

[![The MDEdit editor with its notes sidebar](docs/editor.png)](https://flake.org/apps/mdedit/)

[Open the live editor and quick guide](https://flake.org/apps/mdedit/). The first visit adds example notes, including **MDEdit Guide**, which explains every control and shortcut.

## Run a download

- **Mac.** Unzip the download and open `MDEdit.app`. This Apple Silicon build requires macOS 27.2 or later and is ad hoc signed. It has no Apple notarization. If macOS blocks the first launch, use System Settings → Privacy & Security → Open Anyway.
- **Linux.** On Ubuntu 24.04 x86-64, run `sudo apt install ./mdedit-linux-amd64.deb` to install the app and its dependencies. Start **MDEdit** from the app menu or run `mdedit` in a terminal. The app uses X11 and can run under XWayland. On Linux, closing the window does not yet ask about unsaved changes, so save with Ctrl-S first.
- **Browser.** To run the web package locally, unzip `mdedit-web.zip` and run `python3 serve.py --open` in the extracted directory.

On macOS or Ubuntu, choose **MDEdit → Check for Updates…**, then **Update and Restart**. On Ubuntu, approve the package manager's authorization prompt. MDEdit follows its normal quit procedure and reopens the active editing session. Canceling quit leaves the update installed. Choose **Check for Updates…** again to restart. In the browser, reload the hosted editor.

After a native crash, the next launch can show **View Report**. You can
inspect the diagnostic, copy it, and open this repository's Issues page.
Sharing is manual. A browser failure can show the same controls on the page.

The native app keeps its notes in `~/Documents/MDEdit` and creates the folder if it is missing. To edit another file, pass its path: `mdedit notes.md`. Browser notes live in IndexedDB for the current browser profile and site. Notes saved on one site are not visible on another.

## Review as you write

In a build from this source, click a marked word or press **F7** to inspect a possible spelling error or repeated word. Choose a correction or press **Escape** to leave the text alone. Each correction takes one Undo. The same controls work in Source view.

Spelling works offline with the included [English word list](spelling/NOTICE). Open **Settings → Writing checks** to manage personal words and optional checks. See the [Review guide](examples/MDEdit%20Guide.md#review) for shortcuts and settings.

### Rewrite a phrase in the desktop app

The WebAssembly editor omits AI features. On the desktop, run Ollama with the `gemma3:4b` model installed on this computer. In formatted view, select a short phrase and click **Rewrite**. Choose **Shorter**, **Longer**, **Simpler**, **Technical**, **Elegant**, or **Dry**. Only then does MDEdit send the selected text to local Ollama.

For example, select “are in the process of reviewing” and choose **Shorter**. If Ollama suggests “are reviewing”, click that wording to replace the phrase. **Try again** requests another suggestion. **Dismiss** removes the suggestion and keeps your text.

To get suggestions while you write, turn on **Settings → Auto-review this note with Ollama**. After a pause, MDEdit sends the current paragraph to local Ollama. Click a purple squiggle to see the suggested rewrites. Switching notes turns automatic review off.

## Run from source

With the toolchain installed, run either command from the repository root.

| Command | Result |
| --- | --- |
| `make web` | Build the Wasm editor and landing page, start the loopback server on port 4420, and open one tab in the default browser. |
| `make run` | Build and launch the native x2cui application. Pass arguments with `ARGS`, for example `make run ARGS=notes.md`. |

On macOS, `make native` builds `builds/MDEdit.app` and the development executable `builds/mdedit`. On Linux, it builds `builds/mdedit`.

`make web-build` writes the static site to `builds/site/`. Its `index.html` is the landing page. Open `app.html` for the editor alone. Add `?file=notes.md` to open a named browser note, or `?welcome` to open Welcome.md on every visit, as the landing page does. The native app accepts `--welcome` for the same behavior. The editor uses WebAssembly Memory64, JSPI, and WebGL 2. We test with Chrome.

`embed/` is a separate host that embeds the editor beside its own title field. Run `make -C embed run` for native or `make -C embed web-serve` for the browser version on port 4401. See the [embed demo](embed/README.md).

[docs/REFERENCE.md](docs/REFERENCE.md) describes editing, file commands, the sidebar, the component API, and the Markdown subset. [docs/MARKDOWN-COVERAGE.md](docs/MARKDOWN-COVERAGE.md) lists the supported and unsupported syntax.

### Install the build tools

On macOS, the build uses Apple Command Line Tools, Git, Make, Python 3, Node.js, and Emscripten with `emcc` and `emar` on PATH. The browser build also uses SDL2 through Emscripten. The first build downloads this port. The tested compiler versions are x2c 0.16.3 and Emscripten 6.0.13-git.

The Makefile defaults to `~/.local/x2c`. An existing installation needs x2cui, the native app_native package and its dependencies, the Wasm x2c runtime, and native and Wasm versions of FileStore that provide `FileStore.move`. To build these prerequisites in a new private prefix, run:

```sh
tools/build-toolchain "$PWD/builds/toolchain"
export X2C_HOME="$PWD/builds/toolchain"
make web
```

For a native-only Ubuntu 24.04 build, install `build-essential clang cmake git curl python3 pkg-config libgl-dev libx11-dev libglib2.0-dev`. Run `tools/build-toolchain "$PWD/builds/toolchain" --native-only`, set `X2C_HOME` to that directory, and run `make native-dist`.

The setup script builds x2c, x2cui, app_update, file_store, app_crash and app_native from x2c revision `8cb79d69f42cb08df92977762a4ef08a20e0f121`. It applies `tools/file-store-move.patch` before building FileStore. Set `X2C_REPOSITORY` to an absolute path to build from a local Git repository containing that revision. Use a new destination directory for each install. No sibling source checkout is required. If you build FileStore separately, set `FILE_STORE_PACKAGES` to the package directory that contains it.

MDEdit marks `--check`, `--window-check`, `--shot` and `CUI_SCREENSHOT` as automated runs. For other native automation, set `X2C_APP_TEST=1` only on the test process. This keeps test crashes out of the normal crash notice.

## Verify and package

On macOS with Google Chrome installed, run:

```sh
npm ci
make check
make dist
```

`make check` runs the document model, source model, component, source view, focused-input, focus, transition, and document-command checks natively and under Node. It renders `builds/editor.png`, then loads the landing page in Chrome, waits for the example notes, types into the editor, and checks the full-page layout. `make check-windows` adds the native window checks. `make embed-check` checks the embed demo natively and under Node.

`make dist` writes the macOS app and static web ZIPs to `builds/dist/`. Each includes third-party notices, including the licenses of the bundled fonts. `make serve` runs the source build without opening a browser.

The single 1024 × 1024 PNG in [art/icon.png](art/icon.png) supplies the application icon. The `icon` field in `app-release.json` selects it for `x2c-app-package`. The tool creates the macOS icon, installs the Linux icon under `org.flake.mdedit`, and writes `app-icon.png` and `app.webmanifest` into the web ZIP. The preview build copies both files from the ZIP after packaging.

### Publish the hosted editor

The packager derives the slug and both standard download names. Keep
`.git-archive-id` with the source when exporting a release. The Debian
target selects the standard app_native dependencies with `--native-app`.

The application identity and packaging metadata live in `app-release.json`. Use the toolchain built by `tools/build-toolchain`. Set `X2C_HOME` to that installation. Build `make native-dist` from the release tag on both platforms. Gather both packages in one directory. Run `"$X2C_HOME/bin/x2c-app-package" stage <release-tag> /path/to/gwf.github.io --downloads <package-directory>` to stage the editor under `apps/mdedit/` and the native packages under `downloads/mdedit/`. Review and publish both directories together. After GitHub Pages deploys, run `node tests/site.cjs https://flake.org/apps/mdedit/` to verify the public editor.

Keep the `builds/private/*-symbols.zip` archives from each release build with its tag for crash diagnosis.

### Pair the landing page with the offline editor

Use a clean checkout and an x2c checkout with the Home Screen packager.
Set `X2C_HOME` to the editor toolchain. From the same committed revision run

```sh
work=$(mktemp -d)
tools/build-home-screen /path/to/x2c "$work/editor"
tools/build-landing "$work/landing"
```

On one HTTPS origin, stage the contents of `$work/editor/offline/` at
`/apps/mdedit-offline/`. Stage the three landing files at `/apps/mdedit/`
alongside the ordinary web assets. Keep the ordinary `app.html?welcome`
editor, Full screen and Back in the browser. Check Add to Home Screen from
the landing page itself. The icon opens only the offline editor, which
uses separate notes and drafts. Wait for setup before testing offline.
