# Pre-Shared Keys: Nudge, Transfer, Rotation

Status: phase 0 is on `main`. Phases 1 and 2 and the key date are on branch `psk-nudge`, not merged. Companion: `DESIGN-rosenpass.md` (automatic post-quantum key exchange).

## Why

WireGuard's key exchange rests entirely on Curve25519. Since December 2026 there is credible but unconfirmed concern that 256-bit curves are weaker against classical attack than believed, on top of the long-standing quantum risk. A pre-shared key (PSK) is mixed into the handshake, so recorded traffic stays confidential even if Curve25519 falls, provided the PSK itself never leaked.

WGnext already stores, edits, displays and applies PSKs. What is missing is everything around them: the app never suggests one, can't generate one, and gives no help getting it to the other end or replacing it.

**The main constraint: a PSK must be set on both ends, and WGnext only controls one.** Every feature here has to work with a server that only has `wg` or a router's web page.

## Goals

1. Suggest a PSK where one is missing, without nagging or alarming.
2. Make the safe way to transfer a key the easiest way.
3. Replace a key without locking the user out or dropping the tunnel.

**Server-neutral (decided).** Nothing may assume a particular server. Both directions (key made in WGnext, key made on the server) are equally supported, and vendor-specific steps belong in the website docs, not the app. UniFi can set a PSK per client, so it works like any other server here.

Non-goals: managing servers remotely, syncing PSKs through iCloud, and any claim that a tunnel is "quantum-safe".

## 1. The nudge

Today `TunnelDetailView.peerRows` shows the PSK row only when one is set, so its absence is invisible.

- Always show the row: "Enabled" or **"Not set"**. On "Not set", tapping opens a short explainer with three choices: **Add a key**, **Someone else runs this server**, **Not now**.
- "Someone else runs this server" hides the suggestion for that peer for good. Users of commercial VPNs can't act on it.
- No modal, notification, badge or warning colour. Not in onboarding.
- Mirror it on macOS in `TunnelDetailTableViewController`.

Suggested copy: *"A pre-shared key adds a second secret to this connection. It keeps your traffic private even if the public-key cryptography WireGuard uses is broken in future. You'll need to add the same key on the server."*

The explainer should also say what it doesn't do: it doesn't protect traffic already recorded, and it doesn't hide which peer is connecting.

**Free, not Pro (decided).** Pro only ever gates new features. Security is the core of the app, so everything in this document is free.

### Key date (decided, built)

"Enabled" says nothing about age. The day a key was set goes in the config itself, as a comment under the key:

```
PresharedKey = …
# PresharedKeyCreated = 2026-12-18
```

So it travels with exports, backups and other devices. It's a comment rather than a new key because wg-quick and every other WireGuard client reject unknown keys but ignore comments. A new key would have made every config with a PSK WGnext-only, and older WGnext builds would reject it too. (`ExcludedIPs` and `[OnDemand]` chose explicit keys because silently ignoring them changes behaviour. Ignoring a date changes nothing.)

- **Day only:** enough for a reminder, and reveals less than a time. Gregorian calendar, start of day in the current time zone.
- **Never an error:** a malformed or misplaced comment is ignored, and a date after today becomes today.
- **Set in one place,** `TunnelsManager.add` and `modify`. A new or changed key gets today, unless the text gives a new date (an import, or an edit in the macOS text editor). An unchanged key keeps its date even when the iOS editor drops it. A removed key loses it.
- **Not part of `==`:** a date-only change is saved but doesn't restart the tunnel or reload a running group.
- **Keys with no date** (older configs, MDM): the app records, outside the config, the first day it showed the key. That is approximate, but enough for a reminder to count from.

"Someone else runs this server" and that first-seen day live in app-group defaults, keyed by this device's and the peer's public keys, which survive a rename. Neither holds key material or is exported. How a key arrived (generated, scanned, typed) isn't recorded; nothing needs it yet.

## 2. Generating and transferring

### Generating

`PreSharedKey()` generates a key from 32 random bytes (branch `psk-keygen`). It doesn't share the private-key generator, which fixes some bits for Curve25519.

The same branch fixes that generator. Its random call sat inside an `assert()`, so a build defining `NDEBUG` would have given every user the same private key. No current build configuration does.

### Transfer routes, best first

| Route | Direction | Notes |
|---|---|---|
| Scan a QR code from the server's own screen | server → app | Best. Works with stock tools: `umask 077; wg genpsk \| tee psk \| qrencode -t ansiutf8` |
| Show a QR code in WGnext | app → WGnext or another phone | Needs new QR display code |
| USB drive | either | macOS, or iOS through Files |
| Type it in | app → server console | 44 characters; show in groups of four |
| SSH or HTTPS **with a post-quantum key exchange** | either | Not offline. A recording stays safe, but an active attacker who could forge the server's classical host key could still intercept it. `ssh -v` shows the exchange, e.g. `mlkem768x25519-sha256` |

Warn against email, chat, ordinary router web pages, and SSH without a post-quantum exchange: someone recording that connection could later recover the PSK.

### App changes

- **Scan into one peer.** `QRScanViewController.scanDidComplete` accepts only a complete wg-quick config. Add a mode, opened from the PSK row, that accepts a bare 44-character key. No new format is needed, and any server can produce it.
- **Show as QR**, behind `PrivateDataConfirmation`, hidden when the app leaves the foreground.
- **Server instructions** with the peer's public key filled in, reading the key from standard input so it stays out of shell history:

  ```
  wg set <interface> peer <this device's public key> preshared-key /dev/stdin
  ```

  Say that `wg set` changes only the running interface, so the config file needs the key too.
- **Check code.** A mistyped key may still be valid base64, and the only symptom is a handshake that never completes. Show a 6-character code derived from a labelled SHA-256 of the key, with a one-line command to compute it on the server.
- **Clipboard.** `AppRouter.copyToPasteboard` writes to the general pasteboard, which Universal Clipboard can share. If copying a PSK is offered at all, use `.localOnly` and a short expiry.

## 3. Rotation

### What makes it safe

wireguard-go can replace a PSK on a live peer, and the new key is used only from the next handshake:

```
public_key=<hex>
update_only=true
preshared_key=<hex>
```

Tested with two in-process devices on the pinned wireguard-go version (`1e2c3e5a3c14`), with continuous pings both ways, three runs:

| Step | Result |
|---|---|
| Server changes key, client hasn't | Handshake refused, existing session keeps working |
| Client switches to the new key | Accepted in 4.1–4.5 s |
| Client switches before the server | Refused, session keeps working |
| Client switches back | Accepted in 3.3–3.5 s |
| Packets lost in all of the above | 0 of about 740 per run |
| Keys left mismatched (one run) | Tunnel died after 181 s |

So there is a window of up to three minutes, less the age of the current session, in which a wrong key costs nothing. Going offline on iOS ends that window early (see the implementation notes). Not yet tested: a Linux kernel server, a real network, and iOS suspension.

### Flow: the client holds both keys

1. **Prepare.** Generate a *pending* key and store it beside the current one. Nothing changes on the wire.
2. **Transfer** it with any route above. There is no deadline; the old key keeps working.
3. **Switch.** The user changes the server, then taps **Test new key**. WGnext loads the pending key and requests a handshake:
   - **Succeeds:** the pending key becomes current and the old one is erased.
   - **Fails within about 15 s:** restore the old key and say the server doesn't have the new one yet.
4. **If the user forgets to tap**, the next handshake fails. With a key pending, the extension should try each key in turn instead of letting the tunnel die. This also covers a server reached only through the tunnel, where a mistake would otherwise lock the user out.

Pending keys should expire after a set period (30 days?), with a prompt to finish or discard.

### Implementation notes

- **Don't use `WireGuardAdapter.update()`.** `uapiConfiguration()` sends `replace_peers=true`, which discards the session, and it re-applies network settings. Add a narrow `updatePreSharedKey(peer:key:)` that sends only the lines above.
- **It must also update the adapter's stored settings generator.** On iOS, going offline stops wireguard-go and later rebuilds it from that generator (`didReceivePathUpdate`), so a key changed only on the live device would silently revert. The restart also drops the old session, so the grace window above doesn't survive it: the pending key must be kept in adapter state, and after a restart both keys need trying.
- **Requesting a handshake needs a new Go export** that calls `Peer.SendHandshakeInitiation`. Attempts closer than 5 s apart are ignored silently, so poll `last_handshake_time` for the result instead of assuming.
- **Don't test with a background probe** (`wgProbeOn`). It would use the same identity against the same server, which would move the server's session to the probe and interrupt the live tunnel.
- **Avoid `saveToPreferences` mid-rotation.** `TunnelsManager.modify` notes that on iOS it can deactivate the active tunnel. The likely answer is updating the keychain item in place so its persistent reference stays valid. That needs a prototype, especially from the extension on macOS, where items carry an access list.
- **Groups hold copies.** Failover groups and tunnel-in-tunnel keep private keychain copies of member configs. Rotation must update every copy for the same peer, or failover will bring back the old key. Any running hot spare needs the new key too. Tunnel-in-tunnel has no setter for the outer device yet (only `wgSetInnerConfigTiT`).
- **New IPC message** (type 10) for start, status and cancel. Like `groupReload`, it carries secrets, so it must never be logged.
- **Erasing is best effort.** Swift `Data` copies, keychain backups and old exported configs may outlive the key. Say so in the docs.

### Save check (built, iOS)

A stepping stone to live rotation. After a key is saved on a connected plain tunnel, the app watches what the restarted tunnel reports. A handshake newer than the save means the server accepted the key. Data sent but nothing received, 15 seconds after the tunnel came back, means it didn't: wireguard-go counts handshake initiations as sent and responses as received. An idle tunnel gives no verdict. The detail then offers to put the old key back (or remove a first key), which only helps if the server still has it; nothing is restored automatically. The old key lives in memory only, so it's gone if the app quits. Group members aren't checked, because the group runs rather than the member.

### Reminders

**Decided:** on by default at 90 days, with a setting (Off, 30, 90, 180, 365 days). Shown on the PSK row only: no notifications or badges. A per-peer opt-out ("Someone else runs this server") also silences it, since a reminder nobody can act on is a nag. It ships with the guided "Replace key" flow, not before, because until then replacing a key means editing both ends by hand. Each manual rotation limits how much recorded traffic a leaked key exposes. It is not a substitute for forward secrecy, which is what `DESIGN-rosenpass.md` is for.

## Phases

| Phase | Contents | Depends on |
|---|---|---|
| 0 | Fix the `assert()` in `x25519.c`; add `PreSharedKey()` with tests. **Done, on `main`** | – |
| 1 | "Not set" row, explainer, dismissal, Generate button, bare-key QR scan, server instructions, key date. **Done on `psk-nudge` (iOS; macOS shows the date only)** | 0 |
| 2 | Reminder and its setting, replace flow with a save check (iOS), check code, macOS add and replace. **Done on `psk-nudge`.** Show as QR dropped: a server can't scan one | 1 |
| 3 | Pending key, live test and fallback, single tunnels | 1, plus keychain and kernel-server prototypes |
| 4 | Rotation for groups | 3 |

Phase 1 is useful by itself and carries little risk: it doesn't touch the extension. One caveat: saving a key on an active tunnel through the existing editor restarts it, and the restart fails until the server has the key. The instructions should therefore say to set the server first, then save in WGnext. The live session survives the gap for up to three minutes, and saving in the app needs no connection.

## Open questions

1. Should automatic fallback (step 4) ship with phase 3, or is the explicit **Test new key** button enough at first?
2. On iOS, configs use `AfterFirstUnlock`, so encrypted backups can carry PSKs to a new device. Keep that for convenience, or restrict PSKs to this device?
3. Should managed (MDM) tunnels hide the nudge? Probably yes.
