# Security

## Reporting a vulnerability

Report it privately: open the repository's [Security tab](https://github.com/iCosiSenpai/AetherNX/security/advisories/new) and choose **Report a vulnerability**. Only the maintainer sees the report. Please do not open a public issue for it.

Say what an attacker needs, what they get, and how to reproduce it, with the AetherNX version (AetherNX → About AetherNX) and the macOS or iOS version. Never attach game files, keys or saves.

AetherNX is made by one person: expect a first answer within a week, and a fix in the next release when the report is confirmed. The release notes credit you if you wish.

## Supported versions

Only the [latest release](https://github.com/iCosiSenpai/AetherNX/releases/latest) gets fixes.

## What matters most here

- **The self-update and the engine downloads**: anything that makes AetherNX install a file its checks should refuse ([how engines are checked](docs/engines.md#getting-an-engine)).
- **The link with AetherNX Companion** on the local network: pairing, and what a paired or unpaired device can ask for ([docs/companion.md](docs/companion.md)).
- **Files from other people**: mods, cheats, archives, packages, and `aethernx-studio://` links, when one writes or runs something outside its folder.
- **Your data**: `prod.keys`, saves, account tokens or personal paths that reach a log, a report or the network.

A flaw in another engine that AetherNX can download belongs to that engine's project; tell us too if AetherNX should stop offering it.

## Official downloads

Only the files on [Releases](https://github.com/iCosiSenpai/AetherNX/releases) are official, and `brew install --cask icosisenpai/tap/aethernx` installs the same files from there after checking them. The app is signed with a Developer ID and notarized by Apple; `SHA256SUMS` on each release lists the checksums:

```bash
shasum -a 256 -c SHA256SUMS
```
