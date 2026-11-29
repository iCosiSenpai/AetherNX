# Online play

AetherNX's online play goes through [Nextendo Network](https://nextendo.network), a free online service run by its community, not by Nintendo. Its servers speak the games' own online protocols, and its public integration guide for third-party apps and emulators ([wiki.nextendo.network/developers](https://wiki.nextendo.network/developers)) is the source of everything below. AetherNX uses none of Nextendo's code. AetherNX never contacts Nintendo's servers.

This is the first step: Studio signs in to Nextendo and checks the account and the games' versions. **Games do not connect yet**: the engine's network is still offline by design (`dm/host/hle_net.c`, `hle_offline.c`), and opens in a later step ([Plan](#plan)).

## In Studio

**Settings → Online** has three parts:

- **Play online with Nextendo Network**, off until the person turns it on. While it is off, Studio reads nothing from the Keychain for it and sends nothing to Nextendo.
- **Nextendo Account**: **Sign In with Nextendo…** opens Nextendo's own sign-in and consent page in the system's sign-in window, which shares the browser's sign-in to nextendo.network. Then the pane shows the player's name and friend code and whether the account can play online now: Nextendo needs a confirmed e-mail address and a linked Discord account, and lets an account be online on one device at a time ("online on another device"). **Check Again** asks again; **Sign Out** forgets the sign-in on this Mac and asks Nextendo to end it.
- **Your Games**: the library's games that Nextendo's servers take, each with whether its version is the one they speak.

A game's page has an **Online** fact while online play is on and Nextendo lists the game: *Nextendo takes this version*, or *Nextendo takes version 4.0.1* when the game's version is another one or is not known yet (it shows after the game's first build).

## What AetherNX keeps and sends

- **The password never passes through AetherNX.** The sign-in is OAuth 2.0 with PKCE (RFC 7636, S256) for a public client: no client secret is in the app, the verifier and the state stay in memory for that sign-in only, and Nextendo sends the browser back to `aethernx://oauth/callback`, which the sign-in window catches.
- **The tokens** (an access token for an hour, a refresh token for 30 days, replaced at each renewal) are in this Mac's Keychain, in an item of the app's own bundle ID (`<bundle ID>.nextendo`, "AetherNX: Nextendo Network sign-in"), on this device only: never in iCloud Keychain, the preferences, a log or a URL. A test copy of the app with another bundle ID has an item of its own.
- **The game token** (nx2, 24 hours), which games will send to Nextendo's game servers, is asked for once and kept in memory only. Nextendo gives 20 a minute at most.
- **Requests**: each names the app with `X-Nextendo-Client-Id`, goes over HTTPS with the system's certificate checks, through an ephemeral session (no cookie, no cache on disk), with tokens only in the `Authorization` header. The pane checks the account when it opens, at most once a minute.

| Route | What for |
|---|---|
| `GET /api/oauth/authorize` | The sign-in page (code, PKCE, `scope=game.matchmaking identity friends presence`, state) |
| `POST /api/oauth/token` | The code for tokens; a renewal |
| `POST /api/oauth/revoke` | Sign Out |
| `GET /api/oauth/userinfo` | The player's name, PID and friend code |
| `GET /api/nex-token` | The game token |
| `GET /api/online-status` | Whether the account can play online now (with the game token) |
| `GET /service-catalog/v1/game-catalog` | Which games and versions the servers take |

## Games and versions

Nextendo's servers take each game at one version only. Its game catalog says which: an envelope `{key_id, payload, signature}` whose payload, base64 JSON, is signed with Ed25519 by the key `catalog-key-1` (`Nextendo.catalogKey`). AetherNX uses a catalog only when the signature is good, the document is a `game_catalog` of schema 1, and its `expires_at` has not passed; it reads it again after that. An entry needs the version `versions.accepted` names (policy `exact`); an entry that requires a capability AetherNX does not have shows *Needs a newer AetherNX*. Mario Kart World (Switch 2, `0400C3F00006E000`) is not in the catalog: the integration guide opens it at 1.8.0, which `Nextendo.switch2Versions` carries.

The versions of AetherNX's profiles match Nextendo's for the games both have, Mario Kart 8 Deluxe 4.0.1 and Mario Kart World 1.8.0 among them. A game Nextendo takes is not a game that plays online in AetherNX: that needs the engine's network and a test on the game ([Plan](#plan)).

## Registering AetherNX

Nextendo only signs in an app registered on its developer portal. The maintainer registers it once:

1. On [nextendo.network/developers](https://nextendo.network/developers), signed in with an account that has a verified e-mail address and a linked Discord account, create a **public** application (PKCE, no secret). Its name must not imitate Nextendo or Nintendo.
2. Add the redirect `aethernx://oauth/callback`, and no loopback redirect: once one is registered, Nextendo refuses every other kind, and the custom scheme serves the Mac and the iPhone app with one registration.
3. Choose the scopes `game.matchmaking`, `identity`, `friends` and `presence`.
4. Put the client ID (`nxc_…`, public by design) in `studio/Info.plist`, key `AetherNXNextendoClientID`; AetherNX's is `nxc_XEj73NH3AFMF`. Without one, Settings → Online says the app is not registered and cannot sign in. To try one first: `defaults write io.github.icosisenpai.aethernx nextendoClientID nxc_…` (no setting shows it).

A copy of Studio built and signed ad hoc (`studio/build.sh`) changes signature at each build, so macOS may ask whether it can read the Keychain item made by the one before. A release, signed with the Developer ID, keeps its access.

## Plan

The plan the maintainer approved on 28 November 2026: Nextendo first, then local wireless over the network.

1. **Network base in the engine**, after the engine's sync with nxnative: sockets, `nifm` online, `ssl` with Nextendo's roots in the engine's own store (verification never off), the Nintendo namespace redirected to Nextendo's hosts inside the emulated system, the BAAS id token carrying the game token. Kept in files of its own, so syncs with nxnative stay simple.
2. **The account in Studio** (this step), then in the iPhone app with the same `companion/Sources/Core/Nextendo.swift`.
3. **Mario Kart 8 Deluxe** online (NEX).
4. **Mario Kart World** online (NPLN).
5. **Local wireless between a Mac and an iPhone**, over the local network.
6. **Local wireless over the internet**, through a relay.

Each game is checked on the Mac and the iPhone before it is called online; two Nextendo accounts are needed for a Mac against an iPhone, since an account is online on one device at a time.

## In the code

- [`companion/Sources/Core/Nextendo.swift`](../companion/Sources/Core/Nextendo.swift): the sign-in (PKCE, the redirect), the routes and their errors, the tokens and the Keychain item, the catalog's check and a game's availability. No view; Studio compiles it too (`studio/build.sh`), as it does the companion's live link.
- [`studio/Sources/NextendoAccount.swift`](../studio/Sources/NextendoAccount.swift): the account as Studio holds it (on and off, sign-in window, renewals one at a time, the game token in memory), and the messages in the person's words.
- `OnlineSettings` in [`studio/Sources/SettingsView.swift`](../studio/Sources/SettingsView.swift), and the Online fact of a game's page in [`GameDetailView.swift`](../studio/Sources/GameDetailView.swift).
- Checks: `companion/tests/companion_check.swift` (PKCE against RFC 7636's example, the requests and their answers, the catalog signed with a test key, versions) and `studio/tests/studio_check.swift` (off by default, never on in a read-only run). No network and no Keychain.
