# Rosenpass and Automatic Post-Quantum Keys

Status: design exploration, 17 December 2026. Nothing implemented. Companion: `DESIGN-preshared-keys.md`.

## Recommendation

**Don't commit to shipping Rosenpass yet.** Build `updatePreSharedKey` from `DESIGN-preshared-keys.md` phase 3, which any automatic scheme needs, then run a short Rosenpass spike. Decide after that, using the gates below.

Three reasons to wait:

1. **The protocol is about to change.** The stable release (v0.2.3) appears to speak only protocol V02, with pre-standard Kyber-512. V03, with ML-KEM-512, was merged in October but is unreleased. The only Go implementation is V02 only.
2. **NetBird, the one iOS app found shipping it, is backing out.** It marked Rosenpass deprecated in October and merged its own ML-KEM exchange on 7 December.
3. **WireGuard v2 may replace all of this.** Jason Donenfeld is investigating a post-quantum version, with no design or date. Meanwhile he calls both an offline PSK and a post-quantum exchange feeding the PSK slot good solutions.

## What automatic keys add

| | Curve25519 broken later, traffic recorded now | PSK stolen later | Attacker who can break Curve25519 live |
|---|---|---|---|
| No PSK | Exposed | – | Exposed |
| Offline PSK | Safe | All traffic under that key exposed, if Curve25519 is also broken | Safe |
| Offline PSK, rotated by hand | Safe | Limited to that key's period | Safe |
| Rosenpass | Safe | Keys last about two minutes | Safe |
| In-tunnel ML-KEM, **with** an offline PSK first | Safe | Limited to one exchange period | Safe |
| In-tunnel ML-KEM, no PSK first | Safe only after the first exchange | Limited to one exchange period | **Exposed** |

"Safe" assumes the post-quantum algorithms hold and the long-term keys weren't stolen. For a user who has already shared a key offline, the gain is forward secrecy and no manual rotation. That is worthwhile, but less urgent than getting a first PSK in place.

## Option A: Rosenpass

### How it works

A separate process on each end runs its own handshake on its own UDP port and writes a fresh key into WireGuard's PSK slot about every two minutes.

| Property | Value |
|---|---|
| Long-term key | Classic McEliece 460896: 524,160-byte public key |
| Per-handshake key | Kyber-512 (V02) or ML-KEM-512 (V03) |
| Messages | 1092, 1132 and 176 bytes; fit in a 1280 MTU |
| Key expired without renewal | PSK overwritten with a random key, so the tunnel stops |
| Assurance | Symbolic proofs; one audit (one moderate and three low findings) |

McEliece isn't lattice-based, so Rosenpass doesn't rest on ML-KEM's mathematics alone.

### Where it would fit

```
Network Extension
  WireGuardAdapter ── updatePreSharedKey(peer, key) ──► wireguard-go
        ▲
   PSK source: manual | Rosenpass | in-tunnel KEM
        │
   Rosenpass (Go bridge) ── own UDP socket ──► server:<rosenpass port>
```

- **Network path:** sockets opened by the extension bypass the tunnel, which is what Rosenpass needs. It should run *outside* the tunnel it keys: otherwise one missed renewal sets a random PSK, which cuts off the path needed to renew.
- **Keep the offline PSK.** WireGuard has one PSK slot, and Rosenpass takes it. Rosenpass has its own optional `pre_shared_key` per peer, so the offline key should move there.
- **Startup must fail closed.** Before the first Rosenpass key arrives, an empty PSK slot on both ends would let an ordinary Curve25519-only handshake succeed silently. Start with a random key in the slot and hold the tunnel until Rosenpass delivers one. Never fall back to an older key.
- **Implementation:** `go-rosenpass` (Apache-2.0) is the natural fit for the existing Go bridge. The Rust crate is the reference implementation but would add a second toolchain, libsodium and liboqs, and has no official iOS support.

### Configuration and storage (undecided)

Tunnels are wg-quick text in keychain items. Groups keep private copies, and export, ZIP and MDM carry the same text, so a 524 KB key shouldn't go in it. The likely shape is a few new `[Peer]` keys (Rosenpass endpoint and a hash of the server's public key), with the key files in the app-group container and the private key in the keychain. Exporting then needs either a bundle or a clear message that the Rosenpass identity isn't included. Other WireGuard apps will reject configs with the new keys.

### Problems to solve

| Problem | Why it matters |
|---|---|
| Public keys of 512 KB each way | They don't fit in a QR code or sensibly in wg-quick text. A QR code could carry a *hash* of the server's key, with the key itself fetched over any channel. The client's key must still reach the server |
| Extension memory | The limit is commonly reported as about 50 MB. Keys are about 0.5 MB per peer, and McEliece's working memory is unmeasured |
| Sleep | The extension is suspended while keys expire. After waking, traffic waits for a Rosenpass handshake, then a WireGuard one |
| Battery | Renewing every two minutes wakes the radio even when the tunnel is idle |
| Second UDP port | Networks that allow only the WireGuard port would stop the tunnel |
| Failover groups | Each member needs its own state, and a hot spare needs live keys as well |
| Library health | go-rosenpass is unaudited, depends on a pinned 2023 fork of a crypto library through a `replace` directive, and has reported concurrency bugs fixed only in a fork |
| Server effort | Few packages, and nothing found for UniFi or OpenWrt |

## Option B: ML-KEM exchange inside the tunnel

Both ends run a small ML-KEM exchange through the established tunnel and put the result in the PSK slot. This is Donenfeld's second suggestion. Mullvad works this way at tunnel setup, and NetBird now rotates this way.

**Better than Rosenpass here:** about 3 KB per exchange, no large keys to distribute, no extra public port, and it can run hourly or daily. ML-KEM is in Go's standard library, though `go.mod` would need to move up from Go 1.19.

**Worse:** there is no standard protocol, so it works only with a server helper we write and maintain. `server/echo-responder` sets a precedent for that. It also relies on ML-KEM alone, and needs an offline PSK first to resist a live attacker.

Design rules if we build it:

- **Mix, don't replace:** new key = KDF(current PSK, ML-KEM secret, both public keys, transcript). A flaw in the exchange then can't make things worse than the PSK already in place.
- **Hold user traffic until the first exchange completes** when there is no offline PSK. Anything sent earlier is protected by Curve25519 alone.
- **Hold old and new keys** until a handshake confirms the new one, as in manual rotation. Never overwrite with a random key, because the exchange depends on the tunnel.
- **Start from existing work.** NetBird's `client/internal/pqkem` is described as self-contained and is BSD-3-Clause. Check Mullvad's licences file by file, since some are GPL-3.0-only.
- **External review before release.** Even a small protocol is easy to get wrong.

**iOS routing:** an ordinary extension socket won't enter the tunnel. NetBird hit this and added a private network stack. On iOS 18 and macOS 15, `NEPacketTunnelProvider.virtualInterface` is Apple's supported route. Older versions have a deprecated equivalent.

## Comparison

| | A: Rosenpass | B: in-tunnel ML-KEM |
|---|---|---|
| Works with servers we didn't write | Yes | No |
| Formal analysis and audit | Yes, for the reference implementation | None for ours |
| Setup for the user | Hard | Easy once the helper is installed |
| Fit with iOS limits | Uncertain | Good |
| If WireGuard v2 arrives | Dropped | Dropped |

Either would be free: Pro only gates new features, and security is the core of the app.

Neither helps users of routers and commercial VPNs, who can't install anything on the server. For them the offline PSK remains the answer.

## Plan

1. **Now:** nothing Rosenpass-specific. Build `updatePreSharedKey` as the one way to set a key, whatever its source, including surviving an offline restart. The two-key fallback stays a separate layer on top, used by manual rotation and option B but not by Rosenpass.
2. **Spike (throwaway, macOS first):** go-rosenpass against a v0.2.3 server. Answer:
   - Does it interoperate reliably over 24 hours?
   - What is peak memory in the extension on a real iPhone? Stop if it uses more than about 15 MB.
   - How long is traffic blocked after an hour asleep?
3. **Decide:**

| If | Then |
|---|---|
| V03 is in a stable release, a maintained library supports it, and the spike passes | Ship Rosenpass as experimental, macOS first |
| The spike fails, or V03 is still unreleased by mid-2027 | Consider option B |
| WireGuard v2 publishes a usable design | Stop both and implement v2 |

## Open questions

1. How many WGnext users run their own server with shell access? If few, neither option is worth much.
2. Is a server helper something we want to maintain and take security reports for?

## Not verified

- That v0.2.3 is V02 only (inferred from its manifest), and that go-rosenpass interoperates with it.
- That go-rosenpass supports the `pre_shared_key` option; only the Rust configuration was checked.
- Audit findings, message sizes and Mullvad's design, which come from one research pass and weren't checked a second time.
- Memory figures and the 50 MB limit, which come from forum posts.
- `virtualInterface` in practice; only the SDK header was checked.

## Sources

- Rosenpass: [releases](https://github.com/rosenpass/rosenpass/releases), [whitepaper](https://github.com/rosenpass/rosenpass/blob/main/papers/whitepaper.md), [ML-KEM for V03](https://github.com/rosenpass/rosenpass/pull/1148), [audit](https://github.com/rosenpass/rosenpass-website/blob/main/content/en/blog/pentest_january.md), [iOS support](https://github.com/rosenpass/rosenpass/issues/711)
- [go-rosenpass](https://codeberg.org/cunicu/go-rosenpass) and the [fork with concurrency fixes](https://github.com/royzah/go-rosenpass)
- NetBird: [iOS deprecation notice](https://github.com/netbirdio/ios-client/pull/254), [ML-KEM exchange](https://github.com/netbirdio/netbird/pull/7098), [iOS tunnel routing](https://github.com/netbirdio/netbird/pull/8891)
- [Mullvad's exchange](https://github.com/mullvad/mullvadvpn-app/tree/main/talpid-tunnel-config-client)
- [Donenfeld on WireGuard v2](https://lists.zx2c4.com/pipermail/wireguard/2026-December/009817.html)
