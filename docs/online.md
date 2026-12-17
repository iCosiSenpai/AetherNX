# Online play

AetherNX's online play goes through [Nextendo Network](https://nextendo.network), a free online service run by its community, not by Nintendo. Its servers speak the games' own online protocols, and its public integration guide for third-party apps and emulators ([wiki.nextendo.network/developers](https://wiki.nextendo.network/developers)) is the source of everything below. AetherNX uses none of Nextendo's code. AetherNX never contacts Nintendo's servers.

Studio signs in to Nextendo, checks the account and the games' versions, and starts a game Nextendo takes with what it needs to go online. The engine then reaches Nextendo's servers instead of failing every network call ([Online play through Nextendo Network](reference/services.md#online-play-through-nextendo-network)). **No game has been played online in AetherNX yet**: Mario Kart 8 Deluxe and Mario Kart World are the first to be tried ([Plan](#plan)).

## In Studio

**Settings → Online** has three parts:

- **Play online with Nextendo Network**, off until the person turns it on. While it is off, Studio reads nothing from the Keychain for it and sends nothing to Nextendo.
- **Nextendo Account**: **Sign In with Nextendo…** opens Nextendo's own sign-in and consent page in the system's sign-in window, which shares the browser's sign-in to nextendo.network. Then the pane shows the player's name and friend code and whether the account can play online now: Nextendo needs a confirmed e-mail address and a linked Discord account, and lets an account be online on one device at a time ("online on another device"). **Check Again** asks again; **Sign Out** forgets the sign-in on this Mac and asks Nextendo to end it.
- **Your Games**: the library's games that Nextendo's servers take, each with whether its version is the one they speak.

A game's page has an **Online** fact while online play is on and Nextendo lists the game: *Nextendo takes this version*, or *Nextendo takes version 4.0.1* when the game's version is another one or is not known yet (it shows after the game's first build).

## Starting a game online

When the person starts a game on the Mac with online play on, Studio asks Nextendo, just before the game opens:

1. whether the game is in the signed catalog at the version this Mac has (a game Nextendo does not list starts offline, as always);
2. for the tokens, renewed if their hour is over, and for a game token with at least four hours left: a game cannot renew its token, so a longer session needs a new start;
3. whether the account can play online now (`/api/online-status`): not when it is online on another device, for instance;
4. where the game's connections go and the roots they are checked against (`/api/developers/network-config`), read again after an hour.

If all four are good, the game starts with `DM_ONLINE=nextendo` and the other settings of [Online play](frontends.md#online-play) in its environment, which its app passes to the engine it starts. Otherwise it starts offline, and Studio says why: *Mario Kart 8 Deluxe starts offline: This account is online on another device right now.* A game that is already open comes to the front as it is.

Play waits for these answers at most 15 seconds (`NextendoAccount.onlineStartDeadline`); each request gives up after 15 seconds without data and 30 in all. A Nextendo that has not answered by then starts the game offline: *Mario Kart 8 Deluxe starts offline: Nextendo did not answer in time.*

- **A token Nextendo stops taking before its time.** A game token answered with 401 is dropped and asked for again once; the sign-in stays. An access token answered with 401 is renewed once and the request made again; a renewal Nextendo refuses (`invalid_grant`), or a second 401 with the new token, signs this Mac out and says so. A 401 that names `invalid_client` on the token route is Nextendo refusing the app, not the person's sign-in: it signs no one out.

- **The game token goes into the game's environment and nowhere else**: not into its `env.txt`, the saved choices, a command line, a URL or a log, on the Mac or in the engine.
- **Nextendo's roots** (`ca_pem`) are written to `nextendo-roots.pem` in the app's folder of Application Support (`~/Library/Application Support/<bundle ID>/`). They are public; the engine checks the game's TLS to a redirected name against them alone, never against the system's roots, and never with verification off.
- **Mods and cheats stay off** while a game plays online: Nextendo bans altered play, and the engine cannot tell a mod that changes only a picture from one that changes the race. They come back at the next start offline.
- The PID of the game token is the network service account the game sees, and its user name is user 1's nickname, as Nextendo asks. Animal Crossing: New Horizons needs the account's BAAS user id instead (`nsa` of `/api/me`); Studio does not ask for it yet, so that game would present the PID. The engine takes it (`DM_NEXTENDO_NSA`, [front-end contract](frontends.md)); what is missing is the route's contract: how `/api/me` is authorized, the field's name and type, and its rate limit are in no document this repository has, and nextendo.network's developer pages answered HTTP 521 when this was checked (2026-12-17). A guess could present a wrong id to the game, or a 401 on a scope the sign-in lacks would end the sign-in (`withAccess`), so the route waits for its documentation, with a profile key naming the games that need the id.
- **While the game runs**, Studio tells Nextendo once a minute that the player is in that game (`POST /api/presence`, status 2 with the title ID, platform `emulator`: Nextendo shows a player offline 90 seconds after the last one), and marks this Mac as connected on the account's page (`POST /api/nex-session`, with the game token). One loop follows every game started online: with two running it shows the one started last, and the presence goes back to offline only once none runs, never while another still plays. Friends see AetherNX's name followed by "(Unofficial)", as Nextendo shows every third-party app. Nothing is sent once online play is off or the player signed out, and a failure there changes nothing for the game.

## On the iPhone and iPad

Each game app signs in to Nextendo by itself: the maintainer chose this on 29 November 2026, so the apps' signatures need no shared Keychain group and the client stays in the engine (`dm/ios/Sources/Nextendo.swift`, MIT).

- The launcher has an **Online** section. **Play Online with Nextendo Network** is off until the person turns it on, and while it is off the app reads nothing from the Keychain for it and sends nothing to Nextendo.
- **Sign In with Nextendo…** opens Nextendo's own sign-in and consent page in the system's sign-in sheet, after the system asks whether the game may use nextendo.network to sign in. The sheet shares Safari's sign-in to nextendo.network, so once the person is signed in there, a game should only need the consent (**Authorize**); this is not yet seen on a device. The tokens go to that app's own Keychain item (`<bundle ID>.nextendo`, this device only).
- While it is on, the section shows the account's name, whether it can play online now, and whether Nextendo takes this game at the app's version. **Sign Out** forgets the sign-in in this game and asks Nextendo to end it.
- **Play** asks Nextendo, as Studio does on the Mac ([Starting a game online](#starting-a-game-online)), for four things:
  - the catalog and the version;
  - a game token with at least four hours left;
  - the account's status;
  - the network configuration.

  It then puts the settings in the app's own environment before the engine starts, and Nextendo's roots in `Library/Application Support/nextendo-roots.pem`. A game Nextendo does not list starts as always. For anything else that keeps the game offline, the launcher asks **Play Offline?** with the reason, and the person can start offline or cancel.
- While the game plays online, the app tells Nextendo once a minute that the player is in it, while the app is in front.
- Online play needs the launcher: an app started with `DM_LAUNCHER=0` plays offline.
- Not yet tried on a device.

## What AetherNX keeps and sends

- **The password never passes through AetherNX.** The sign-in is OAuth 2.0 with PKCE (RFC 7636, S256) for a public client: no client secret is in the app, the verifier and the state stay in memory for that sign-in only, and Nextendo sends the browser back to `aethernx://oauth/callback`, which the sign-in window catches.
- **The tokens** (an access token for an hour, a refresh token for 30 days, replaced at each renewal) are in this Mac's Keychain, in an item of the app's own bundle ID (`<bundle ID>.nextendo`, "AetherNX: Nextendo Network sign-in"), on this device only: never in iCloud Keychain, the preferences, a log or a URL. A test copy of the app with another bundle ID has an item of its own. The item is replaced in place (`SecItemUpdate`, else `SecItemAdd`), never deleted first: if the Keychain refuses a write, the last saved sign-in stays there, the new one lasts until the app quits, and the Online pane says so. It goes to the data protection keychain (this device only, after the first unlock) when the app may use it; on a Mac that takes an application identifier from a provisioning profile, which a Developer ID or an ad-hoc build of Studio does not have (`errSecMissingEntitlement`, checked on 2026-12-17), so there the item stays in the login (file) keychain, and a sign-in that keychain kept moves over once an entitled build reads it.
- **Turning online play off is not a sign-out.** The sign-in stays in the Keychain for when it is on again; nothing of it stays in memory, and nothing reads, renews or sends it, while it is off. Sign Out removes it here and asks Nextendo to end it.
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
| `GET /api/developers/network-config` | Where a game's connections go and Nextendo's roots, before a game starts online |
| `POST /api/presence` | What friends see while a game started online runs, once a minute |
| `POST /api/nex-session` | This Mac shown as connected on the account's page, with the game token |
| `GET /service-catalog/v1/game-catalog` | Which games and versions the servers take |

## Games and versions

Nextendo's servers take each game at one version only. Its game catalog says which: an envelope `{key_id, payload, signature}` whose payload, base64 JSON, is signed with Ed25519 by the key `catalog-key-1` (`Nextendo.catalogKey`). AetherNX uses a catalog only when the signature is good, the document is a `game_catalog` of schema 1, and its `expires_at` has not passed; it reads it again after that. An entry needs the version `versions.accepted` names (policy `exact`); an entry that requires a capability AetherNX does not have shows *Needs a newer AetherNX*. Mario Kart World (Switch 2, `0400C3F00006E000`) is not in the catalog: the integration guide opens it at 1.8.0, which its profile carries (`nextendo_version`, [profile keys](../dm/games/README.md#keys)). Studio gets it from `aethernx scan` and the iPhone app from its Info.plist (`DMNextendoVersion`), and both hand it to the catalog's check, so the client names no game.

The versions of AetherNX's profiles match Nextendo's for the games both have, Mario Kart 8 Deluxe 4.0.1 and Mario Kart World 1.8.0 among them. A game Nextendo takes is not yet a game that plays online in AetherNX: that needs a test on the game ([Plan](#plan)).

## Registering AetherNX

Nextendo only signs in an app registered on its developer portal. The maintainer registers it once:

1. On [nextendo.network/developers](https://nextendo.network/developers), signed in with an account that has a verified e-mail address and a linked Discord account, create a **public** application (PKCE, no secret). Its name must not imitate Nextendo or Nintendo.
2. Add the redirect `aethernx://oauth/callback`, and no loopback redirect: once one is registered, Nextendo refuses every other kind, and the custom scheme serves the Mac and the iPhone app with one registration.
3. Choose the scopes `game.matchmaking`, `identity`, `friends` and `presence`.
4. Put the client ID (`nxc_…`, public by design) in `studio/Info.plist`, key `AetherNXNextendoClientID`; AetherNX's is `nxc_XEj73NH3AFMF`. Without one, Settings → Online says the app is not registered and cannot sign in. To try one first: `defaults write io.github.icosisenpai.aethernx nextendoClientID nxc_…` (no setting shows it).

A copy of Studio built and signed ad hoc (`studio/build.sh`) changes signature at each build, so macOS may ask whether it can read the Keychain item made by the one before. A release, signed with the Developer ID, keeps its access.

## Local wireless

A game's local wireless (`nn::ldn`: one console makes a network of its own and the others nearby join it) plays between Macs, iPhones and iPads on the same network when **Local wireless** is on in the game's settings (`DM_LDN=lan`, [settings](settings.md#local-wireless)). It needs no Nextendo account and no internet, and it is never on together with online play: a start with both plays online, and the engine logs a `[RED]` line for local wireless ([Local wireless over the local network](reference/services.md#local-wireless-over-the-local-network)).

- **Finding a network.** A device that creates one advertises it on the local network with DNS-SD as `_aethernx-ldn._udp`; a scan asks every device it finds for its network, and the game's own scan filter picks from the answers. The system asks once for access to the local network (the apps' `NSLocalNetworkUsageDescription` and `NSBonjourServices`). On a network that does not carry multicast DNS (some guest and office Wi-Fi), `DM_LDN_PEERS=<host>:<port>,…` names the devices a scan asks instead, and `DM_LDN_LINK=:<port>` fixes the port each one listens on.
- **Joining.** The joining device proves that it knows the network's passphrase with an HMAC-SHA256 over a random value the creating device sends: the passphrase itself never leaves the device. The creating device applies the game's accept policy, its player limit (8 at most) and its local communication version, and refuses with the Switch's own result codes, so the game shows its own message.
- **The game's traffic.** Each device gets the address a Switch would have on that network (`169.254.x.1` for the one that created it, `.2` and up for the others), and the game's UDP sockets send and receive on it as on a Switch; a broadcast reaches every other device of the network. One UDP socket per device carries it, together with the network's state once a second; a device not heard from for 5 seconds has left.
- **Limits.** UDP only: a TCP socket on the network logs `[RED]`. The traffic is not encrypted, as a Switch's is with the passphrase: another device on the same Wi-Fi can read it. Wi-Fi through a router adds latency that a Switch's direct link does not have. **No game has been played over local wireless yet.**

## Plan

The plan the maintainer approved on 28 November 2026: Nextendo first, then local wireless over the network.

1. **Network base in the engine**, after the engine's sync with nxnative: sockets, `nifm` online, `ssl` with Nextendo's roots in the engine's own store (verification never off), the Nintendo namespace redirected to Nextendo's hosts inside the emulated system, the BAAS id token carrying the game token. Kept in files of its own (`hle_online.c`, `hle_net_host.c`, `hle_tls.c`), so syncs with nxnative stay simple. Written; not yet tried with a game.
2. **The account in Studio**, and a game started online from it (done on the Mac); then each game app on the iPhone and iPad, which signs in by itself ([On the iPhone and iPad](#on-the-iphone-and-ipad); written, not yet tried on a device).
3. **Mario Kart 8 Deluxe** online (NEX). Nothing of its own: the network base covers what Nextendo's guide asks for it. Not yet tried.
4. **Mario Kart World** online (NPLN). Written: besides the base, its own TLS library finds Nextendo's roots among the console's built-in certificates ([the reference](reference/services.md#online-play-through-nextendo-network)). Not yet tried.
5. **Local wireless between a Mac and an iPhone**, over the local network ([Local wireless](#local-wireless)). Written (`hle_ldn.c`); not yet tried with a game.
6. **Local wireless over the internet**, through a relay. Not written: a relay is a server that someone keeps running, which is the maintainer's choice to make.

Each game is checked on the Mac and the iPhone before it is called online; two Nextendo accounts are needed for a Mac against an iPhone, since an account is online on one device at a time. On 6 December 2026 the maintainer stopped the tests: what is written stays as it is, untried with a game, until someone with the games runs it.

## In the code

- [`dm/ios/Sources/Nextendo.swift`](../dm/ios/Sources/Nextendo.swift): the sign-in (PKCE, the redirect), the routes and their errors, the tokens and the Keychain item, the catalog's check and a game's availability. No view. It is the engine's (MIT); the game apps on the iPhone and iPad sign in with it, and Studio compiles it too (`studio/build.sh`).
- [`dm/ios/Sources/GameOnline.swift`](../dm/ios/Sources/GameOnline.swift): a game app's own account, its launcher's Online section and Play's online start (`GameOnline.prepare`), with the presence while it plays.
- [`studio/Sources/NextendoAccount.swift`](../studio/Sources/NextendoAccount.swift): the account as Studio holds it (on and off, sign-in window, renewals one at a time, the game token in memory), what a game needs to start online (`onlineStart`), and the messages in the person's words. `AppModel.play` passes that to the game's app.
- Preferences → Online in [`studio/Sources/UI/Preferences/OnlinePane.swift`](../studio/Sources/UI/Preferences/OnlinePane.swift), and a game's Online section of Details in [`OnlineDetails.swift`](../studio/Sources/UI/Details/OnlineDetails.swift).
- Checks: `companion/tests/companion_check.swift`, which `test_companion.py` compiles with `dm/ios/Sources/Nextendo.swift` (PKCE against RFC 7636's example, the requests and their answers, the network configuration, the presence, a game's environment, the catalog signed with a test key, versions) and `studio/tests/studio_check.swift` (off by default, never on in a read-only run). No network and no Keychain.
