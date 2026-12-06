# BlaziumLauncher

Desktop player for [Blazium Games](https://blazium.games). It installs and plays store games. It is not [BlaziumHub](https://github.com/blazium-games/blazium-hub), which installs editors.

## Install

Download BlaziumLauncher from [blazium.games/app](https://blazium.games/app). That page shows the version, filenames, sizes, and checksums from the launcher catalog. Windows 10 or 11, 64-bit: run the signed setup. The program is `BlaziumLauncher.exe` at `{autopf}\Blazium\Games`, with `crash_reporter.exe` beside it. `blazium-cli` and `chauffeur` live in `{autopf}\Blazium`, next to `Engine` (BlaziumHub). Crash reports go to `https://crash.blazium.app/v1/reports`. Linux is the Debian package `blazium-games_<version>_amd64.deb` (installs to `/opt/blazium/games` with `sudo apt install ./blazium-games_<version>_amd64.deb`). There is no arm64 or macOS build. An installed app updates itself from the catalog.

The release job also publishes the installers to `https://cdn.blazium.online/launcher/<version>/` and the catalog to `https://cdn.blazium.online/launcher/launcher.json`. The launcher, its installer and chauffeur come from the games CDN, `cdn.blazium.online`. BlaziumHub, `blazium-cli` and `crash_reporter` come from the engine CDN, `cdn.blazium.app`. `blazium-cli update` reads the games CDN catalog first and falls back to the `launcher.json` on the GitHub release. The upload uses the `DO_ACCESS_KEY`, `DO_SECRET_KEY`, `DO_SPACE_NAME` and `DO_SPACE_REGION` secrets from the `production` environment, so it waits for an approval.

## Platform

- Docs: [docs.blazium.games](https://docs.blazium.games) and the map [llms.txt](https://docs.blazium.games/llms.txt)
- Skills: `npm install @blazium-games/skills`, or Cursor Settings > Plugins > `blazium-games/games_skill`. Index: [SKILL_TREE.md](https://github.com/blazium-games/games_skill/blob/master/SKILL_TREE.md)
- MCP: [developer server](https://docs.blazium.games/docs/mcp) at `https://mcp.blazium.games/developer` (`/mcp` still reaches it), and [player server](https://docs.blazium.games/docs/mcp/player) at `https://mcp.blazium.games/player`
- CLI: `npm install -g @blazium-games/cli` (`chauffeur`), guide at [docs.blazium.games/docs/cli](https://docs.blazium.games/docs/cli)
- Launcher: BlaziumLauncher at `{autopf}\Blazium\Games` on Windows. Shared tools are in `{autopf}\Blazium`. Setup from [Releases](https://github.com/blazium-games/games_launcher/releases), guide at [desktop app](https://docs.blazium.games/docs/storefront/desktop-app)
- Support: [blazium-games/support](https://github.com/blazium-games/support/issues). Status: [status.blazium.games](https://status.blazium.games)

## This repo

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

### Forks and pull requests

The launcher source is public, but the export templates are not. They come from private `games_module` releases, and the export job needs the `GAMES_MODULE_READ_TOKEN` secret. The `check` job (env example, packaging files, Python and Godot tests) runs for everyone, including forks. The `export`, `package-*` and `release` jobs run only on `main` in this repository, so a fork cannot produce a signed installer. Run the project from the Blazium editor to develop locally.

## Licenses and notices

- This repository is MIT licensed, see [LICENSE](LICENSE).
- The installers ship `LAUNCHER_LICENSE.txt`, `NOTICE.txt`, `ENGINE_LICENSE.txt` and `ENGINE_COPYRIGHT.txt` (the engine's MIT license and third-party notices) from `packaging/notices/`. Refresh the `ENGINE_*` files when `ci/templates.lock.json` points at a new engine build.
- The export template also contains the Blazium host module. That module is closed source and is not part of this repository.
- Never put a token or key in this repository. `tests/python/test_repo_hygiene.py` fails on GitHub, DigitalOcean and private-key patterns, and `.gitleaks.toml` configures the same scan for gitleaks.

## License

Licensed under the MIT License — see [LICENSE](LICENSE).
