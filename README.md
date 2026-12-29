<p align="center">
  <img src="docs/media/banner.png" alt="Blazium Games Launcher: install, update and play your Blazium Games library on Windows and Linux" width="100%">
</p>

<p align="center">
  <a href="https://blazium.games/app"><b>Download</b></a> ·
  <a href="https://blazium.games">Store</a> ·
  <a href="https://docs.blazium.games/docs/storefront/desktop-app">Guide</a> ·
  <a href="https://blazium.app/platform">About the platform</a> ·
  <a href="https://github.com/blazium-games/support/issues">Support</a> ·
  <a href="https://status.blazium.games">Status</a>
</p>

# Blazium Games Launcher

The desktop app for [Blazium Games](https://blazium.games). Sign in once, and it keeps every game you own or downloaded for free in one library: it installs them, keeps them up to date and starts them. Friends, chat and game invites are built in, and `blazium://` links on the website open straight in the app.

It runs on Windows 10 and 11 (64-bit) and on Linux (x86_64). Linux downloads are a `.deb` and a portable AppImage. It is free. Windows updates automatically. You don't need an account to download it.

> This is the app for **playing** games. To make games with the Blazium Engine, you want [Blazium Hub](https://github.com/blazium-games/blazium-hub) instead. The two install side by side.

<p align="center">
  <img src="docs/media/launcher-tour.gif" alt="A walkthrough of the launcher: sign in, home, search, a game page, checkout, library, install, wallet, friends, chat and profile" width="900">
</p>

<sub>Every screen above uses the launcher's built-in sample data (<code>--ui-preview</code>), so no real account, game or payment appears. A full-quality version is in <a href="docs/media/launcher-tour.mp4">docs/media/launcher-tour.mp4</a>.</sub>

## Portable Linux download

Linux x86_64 (.deb) installs the application and registers the desktop link handler. Linux x86_64 (AppImage) runs without a system installation. For a portable copy, make the AppImage executable and run it. Download a new copy to update.

Use the version shown on the download page in place of VERSION. Compare the SHA-256 checksum before running the file. The detached signature has the same filename with `.asc` appended.

```sh
chmod +x BlaziumLauncher-VERSION-x86_64.AppImage
./BlaziumLauncher-VERSION-x86_64.AppImage
```

If FUSE is unavailable, run `./BlaziumLauncher-VERSION-x86_64.AppImage --appimage-extract-and-run`.

## What you can do

| | |
|---|---|
| <img src="docs/media/library.png" alt="Library with play, update, details and uninstall buttons" width="420"> | **Your library.** Every game you own, with Play, Install, Update and Uninstall. Updates are flagged, and you can play the version you already have. Games you removed from your account but still have installed are listed separately so you can clean them up. If you are offline, it shows your library from the last time it synced. |
| <img src="docs/media/game.png" alt="A game page with price, editions, changelog and play button" width="420"> | **Game pages.** Price, editions and the changelog. From here you can play, chat in the game's channel, write a review or report a bug straight to the developer. |
| <img src="docs/media/checkout.png" alt="Checkout offering pay with balance or pay by card" width="420"> | **Buying.** Pay from your Blazium Games balance or by card. Free games and donations work too, and you can redeem a game key. |
| <img src="docs/media/wallet.png" alt="Wallet with available balance and add funds" width="420"> | **Wallet.** See your balance and credit, and add funds. Refunds go back to your balance. |
| <img src="docs/media/friends.png" alt="Friends window with requests, friends and who is playing" width="420"> | **Friends.** Add people by username, accept requests, and see who is online and what they are playing. |
| <img src="docs/media/chat.png" alt="Chat window with a friend tab and an invite button" width="420"> | **Chat.** One tab per friend and per game, on the Blazium Games chat network. The launcher asks before it sends a message or a game invite. |

It also:

- opens `blazium://install/<game>`, `blazium://game/<game>` and `blazium://buy/<game>` links from the store;
- signs you in through your browser, with a link you can open on any device if the browser doesn't start;
- can install and update the `blazium-cli` command line tool for you from the Profile page;
- opens the Blazium crash reporter after a crash if you turned that on, so you can choose to send a report. It is off until you select it on the sign-in page or on your profile. It stays off for a student account while its class has no confirmation that the student is 18 or older.

## Install

1. Go to [blazium.games/app](https://blazium.games/app). It shows the current version, file names, sizes and checksums.
2. **Windows:** run the signed setup, `BlaziumLauncher-Setup-<version>.exe`.
   **Linux:** `sudo apt install ./blazium-games_<version>_amd64.deb`, or download `BlaziumLauncher-<version>-x86_64.AppImage`, run `chmod +x` on it, and start it. The AppImage does not need root.
3. Open Blazium Games and sign in.

There is no macOS or arm64 build. On Windows, the installed app updates itself. On Linux, download the new `.deb` from [blazium.games/app](https://blazium.games/app) and install it with the same command.

## For developers

Want your game in players' libraries? Publish it on [Blazium Games](https://blazium.games) and upload builds with the `chauffeur` CLI (`npm install -g @blazium-games/cli`). The [platform overview](https://blazium.app/platform) and the [docs](https://docs.blazium.games) cover pages, builds, payments, multiplayer and the SDKs.

To work on the launcher itself, open this folder in the Blazium editor. `--ui-preview` fills it with sample data, and `scripts/ui_shots.gd` takes a screenshot of every screen:

```bash
blazium --path . --script res://scripts/ui_shots.gd -- --hold-boot --ui-preview --shots ./shots
```

## Reference

### Install details

Desktop player for [Blazium Games](https://blazium.games). It installs and plays store games. It is not [BlaziumHub](https://github.com/blazium-games/blazium-hub), which installs editors.



Download BlaziumLauncher from [blazium.games/app](https://blazium.games/app). That page shows the version, filenames, sizes, and checksums from the launcher catalog. Windows 10 or 11, 64-bit: run the signed setup. The program is `BlaziumLauncher.exe` at `{autopf}\Blazium\Games`, with `crash_reporter.exe` beside it. `blazium-cli` and `chauffeur` live in `{autopf}\Blazium`, next to `Engine` (BlaziumHub). Crash reports go to `https://crash.blazium.app/v1/reports`. Linux is the Debian package `blazium-games_<version>_amd64.deb` (installs to `/opt/blazium/games` with `sudo apt install ./blazium-games_<version>_amd64.deb`) and the portable `BlaziumLauncher-<version>-x86_64.AppImage`. There is no arm64 or macOS build. On Windows, an installed app updates itself from the catalog. On Linux, it opens the download page, because the `.deb` has no package source. The catalog lists the `.deb` before the AppImage, and `blazium-cli update apply --product launcher` installs that `.deb`.

The release job also publishes the installers to `https://cdn.blazium.online/launcher/<version>/` and the catalog to `https://cdn.blazium.online/launcher/launcher.json`. The launcher, its installer and chauffeur come from the games CDN, `cdn.blazium.online`. BlaziumHub, `blazium-cli` and `crash_reporter` come from the engine CDN, `cdn.blazium.app`. `blazium-cli update` reads the games CDN catalog first and falls back to the `launcher.json` on the GitHub release. The upload uses the `DO_ACCESS_KEY`, `DO_SECRET_KEY`, `DO_SPACE_NAME` and `DO_SPACE_REGION` secrets from the `production` environment, so it waits for an approval.

### Mods

Before a mod is installed, the launcher says that a mod can run code. The page of an installed game lists its mods, with a switch for each one. A mod that is off has no files in the `mods` folder of the game. The launcher does not install a mod over a file of another mod. The switch is only on this computer and works without a network.

### Platform links

- Docs: [docs.blazium.games](https://docs.blazium.games) and the map [llms.txt](https://docs.blazium.games/llms.txt)
- Skills: `npm install @blazium-games/skills`, or Cursor Settings > Plugins > `blazium-games/games_skill`. Index: [SKILL_TREE.md](https://github.com/blazium-games/games_skill/blob/master/SKILL_TREE.md)
- MCP: [developer server](https://docs.blazium.games/docs/mcp) at `https://mcp.blazium.games/developer` (`/mcp` still reaches it), and [player server](https://docs.blazium.games/docs/mcp/player) at `https://mcp.blazium.games/player`
- CLI: `npm install -g @blazium-games/cli` (`chauffeur`), guide at [docs.blazium.games/docs/cli](https://docs.blazium.games/docs/cli)
- Launcher: BlaziumLauncher at `{autopf}\Blazium\Games` on Windows. Shared tools are in `{autopf}\Blazium`. Setup from [Releases](https://github.com/blazium-games/games_launcher/releases), guide at [desktop app](https://docs.blazium.games/docs/storefront/desktop-app)
- Support: [blazium-games/support](https://github.com/blazium-games/support/issues). Status: [status.blazium.games](https://status.blazium.games)

### How this repo works

Library, friends, and game chat on `irc.blazium.online`. It does not replace a BlaziumHub install. When `blazium-cli` is already installed, this installer leaves BlaziumHub's `blazium://` handler and `hub_remote.json` alone. Either installer can download the other into the same `{autopf}\Blazium` root.

| URI | Action |
|-----|--------|
| `blazium://install/<uuid>` | Open that game's install page |
| `blazium://game/<uuid>` | Open the game |
| `blazium://buy/<uuid>` | Open the store page. Does not install. |
| `blazium://hub` and `blazium://install?version=` | Hub and the editor. Not this app. |

Export templates are not in this repo. The installer is how you run it.

CI builds the launcher only with the `blazium-games/games_module` release pinned in `ci/templates.lock.json`, and only when the editor and export template match the SHA-256 digests there. Without that file the export job stops. To pin a release you have vetted, download its editor and template assets and run:

```bash
python3 ci/templates_pin.py pin --tag <templates tag> --dir <download dir> <editor and template asset names>
```

#### Forks and pull requests

The launcher source is public, but the export templates are not. They come from private `games_module` releases. Pushes in this repository use the `GAMES_MODULE_READ_TOKEN` secret to download that release for the editor tests. A pull request from a fork does not receive the secret, so those tests are skipped there and the other Python checks still run. The `export`, `package-*` and `release` jobs run only on `main` in this repository, so a fork cannot produce a signed installer. Run the project from the Blazium editor to develop locally.

### Licenses and notices

- This repository is MIT licensed, see [LICENSE](LICENSE).
- The installers ship `LAUNCHER_LICENSE.txt`, `NOTICE.txt`, `ENGINE_LICENSE.txt` and `ENGINE_COPYRIGHT.txt` (the engine's MIT license and third-party notices) from `packaging/notices/`. Refresh the `ENGINE_*` files when `ci/templates.lock.json` points at a new engine build.
- The export template also contains the Blazium host module. That module is closed source and is not part of this repository.
- Never put a token or key in this repository. `tests/python/test_repo_hygiene.py` fails on GitHub, DigitalOcean and private-key patterns, and `.gitleaks.toml` configures the same scan for gitleaks.

## License

Licensed under the MIT License — see [LICENSE](LICENSE).

### Native release symbols

Use a reviewed games_module template release that includes encrypted Breakpad companions. Pin the editor, template images and matching `.cms` files together with `ci/templates_pin.py pin`. Keep the existing lock until that release has been reviewed. A binary-only pin cannot be used for publication.

The private template producer needs the public certificate in `SYMBOL_RECIPIENT_CERT`. Store the matching `SYMBOL_UNWRAP_KEY` as a secret of the protected `production` environment in games_launcher. Keep its existing launcher project deploy key. The template producer receives only the public encryption certificate. Each final image is checked again before packaging. The symbol upload uses the registered launcher build ID and checks the returned debug IDs and SHA-256 digests. Never include a PDB, private key or unencrypted symbols in the installer.
