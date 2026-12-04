# Maprisma Price Watch

Watches product prices in online shops and tells you when one drops: a Flutter app for the Maprisma
desktops (COSMIC, KDE Plasma, Hyprland), with the family's look, keys and 8 languages. Price Watch
reads each shop page itself (JSON-LD, microdata, Open Graph) and shows only prices it found there.
The user manual is in [docs/manual](docs/manual) (8 languages; `python3 docs/manual/build.py --all`
builds the PDFs).

## Install

As an AppImage (x86_64, no install): download `Maprisma-Price-Watch-<version>-x86_64.AppImage` and its
`.sha256` from [Releases](https://github.com/maprisma/price-watch/releases), then

```sh
sha256sum -c Maprisma-Price-Watch-*-x86_64.AppImage.sha256
chmod +x Maprisma-Price-Watch-*-x86_64.AppImage
./Maprisma-Price-Watch-*-x86_64.AppImage
```

The AppImage is the app window only: the bar icons (COSMIC applet, KDE/Hyprland tray) and the
background checks (a systemd user timer) come with the installed version. The release also has
`maprisma-price-watch-<version>-x86_64.tar.gz` (the built bundle with the core CLI and bar icons,
desktop entries, icons and the systemd unit templates; it installs nothing by itself). Releases are
built with `tools/build-release.py` and `packaging/build-appimage.py`.

## Build and run

From the source (Flutter, Dart, cargo; no administrator rights needed):

```sh
git clone https://github.com/maprisma/price-watch.git maprisma-price-watch
cd maprisma-price-watch
FLUTTER=/path/to/flutter/bin tools/install-local   # build and install for this user
tools/install-local --no-build                     # install the last build again
```

It installs into `~/.local/lib/maprisma-price-watch` with links in `~/.local/bin`, desktop entries,
icons, the bar icon (tray on KDE Plasma/Hyprland, applet on COSMIC) and the systemd user timer.
Tests: `dart test` in `packages/maprisma_price_watch_core`, `flutter test` in `flutter_app`,
`cargo test` in `bar`.

## What it does on your computer

| What | Where (file → function) | When | Scope |
| --- | --- | --- | --- |
| Background checks | `background.dart` → `BackgroundControl` (`systemctl --user enable/disable --now maprisma-price-watch.timer`) | only when you switch them on in Settings › Background checks | your user's systemd; the timer runs `maprisma-price-watch-core` every minute, each watch at its own interval |
| Notifications | `notify.dart` → `Notifier.send` (`gdbus call` to the bar icon, else `org.freedesktop.Notifications`); `bar/src/relay.rs` | when a watched price drops | session bus; title and shop name are plain text (markup characters replaced, length capped) |
| AI helper (Ask AI) | `ai/ask_ai.dart` → `AskRunner.run`; `search_service.dart` → `PriceSearch.helper` | only when you start an Ask AI search | the helper chosen in Maprisma Settings › AI (Claude Code, Codex in bubblewrap, pi, Hermes, catalog CLIs from `/usr/lib/maprisma/data/helpers.json`), no tools, a private 0700 work folder, time and size limits |
| Model servers at 127.0.0.1 | `ai/ask_ai.dart` → `ensureLocalServer` (`systemctl --user start --no-block llama-server.service`; Ollama, by its port or provider name, is never started: "Ollama is not running") | when pi or Hermes runs a model of a loopback llama-server that is not running | your user's services on loopback, only ports owned by you or a system service |
| Dictation | `maprisma-voice` | when you press the microphone | through Maprisma's voice helper |
| Links, manual, AI settings | `xdg-open` (`flutter_app/lib/services.dart`); `maprisma-settings --page ai` | when you open a shop page, the manual (the PDF that comes with the app, a local `file://` address) or Settings › AI › Open | your browser or PDF viewer; Maprisma Settings |

The AI helper is never chosen silently: a helper chosen in Maprisma Settings › AI that is not ready
(or settings that can't be read) means Ask AI says so and sends nothing; Automatic prefers a
llama.cpp or LM Studio model, then Ollama, AI agents last (maprisma-kit's order).

**Every send names its destination first.** Ask AI shows, above Search and on a session's Search
again, where the request goes: the helper, and when it runs a model of a model server, that server's
address (e.g. "pi · gemma, with the model server at 127.0.0.1:8080"). Beside it, always: "<helper>
may pass your request on to other services (for example a cloud model); Maprisma Price Watch cannot
check this." That holds for a model server at 127.0.0.1 too (Ollama may run a cloud model, and any
server there could be a proxy), so Price Watch makes no promise about where a request ends up. A
helper that changed in Maprisma Settings after the page named it is not asked: the search says so.
The command line's `ask` and `watch` (a product name, unless `--no-ai`) print the same note on
stderr before the request is sent.

## What Price Watch sends

- Page requests to the shops you watch (https only, public addresses only, robots.txt honoured,
  politely spaced) and their product pictures.
- With web search: your search words to the engines you switched on (DuckDuckGo; with your keys
  Brave Search and Google; your SearXNG server).
- The European Central Bank's daily exchange rates; a shop's domain to its registry (IANA/RDAP);
  with a Safe Browsing key, the shops' addresses to Google.
- With Ask AI: your request, the area, how it was read and your preferred shops' domains to the
  chosen AI helper — nothing else. The helper may pass them on to other services (for example a
  cloud model); Price Watch cannot check this.

Your watches, prices and notes are kept in `~/.local/state/maprisma-price-watch/watch.db`, settings
in `~/.config/maprisma-price-watch`; Price Watch never sends your notes.

## Licence

See [LICENSE](LICENSE).
