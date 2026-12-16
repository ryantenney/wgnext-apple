# WGnext: iOS and Android portability assessment

Assessed 2026-12-13 against `wgnext-apple` at `b583124` and `wireguard-android` at `e7b3a3c` (upstream 1.0.20260315).

## Summary

About 28% of the fork's code carries to Android as code or as a near line-by-line Kotlin translation, and that 28% holds most of the engineering risk: the Go data-plane mechanisms and the failover state machine. The other 72% is UI and Apple plumbing whose design carries but whose code does not.

The Android repo (`ryantenney/wireguard-android`) is unmodified upstream at version 1.0.20260315. Every WGnext feature is absent there, so this is a port into a clean base.

| Share of fork-authored source (about 38,700 lines) | Lines | How it moves |
| --- | --- | --- |
| Go bridge, wire protocols, echo responder | 2,700 (7%) | Reused as code from one shared Go module |
| Platform-free logic in Swift | 8,000 (21%) | Translated to Kotlin, same structure and constants |
| NetworkExtension, keychain and IPC plumbing | 7,100 (18%) | Redesigned on Android APIs; several pieces get smaller |
| UIKit, AppKit, SwiftUI, WidgetKit | 20,300 (53%) | Rewritten; flows, copy and view models serve as the spec |

Line counts come from files carrying the fork's copyright header, so edits inside upstream files are not counted.

### Recommendations

1. Bump iOS to current wireguard-go, then move the Go core into one module that both apps import.
2. Port in dependency order: shared config dialect, in-place config swap, failover groups, background probes and hot spare, then tunnel-in-tunnel and warm spare.
3. Treat on-demand rules as the one feature that needs new design. Android has no OS-level rule evaluator, so the app has to supply one.
4. Take four things from Android into iOS: automation hooks (App Intents), a Control Center toggle, QR import from an image, and tolerance for Android's per-app config keys.

Android upstream is thin compared with the fork: 7,100 lines of Kotlin UI and a 227-line Go bridge. The flow of features is mostly iOS to Android.

## Where the two codebases stand

The Apple app is a deep fork; the Android app is stock. The structural differences below decide how each feature moves.

|  | WGnext Apple | Android (upstream) |
| --- | --- | --- |
| Base | wireguard-apple 1.0.16 plus about 38,700 fork lines | 1.0.20260315, no fork commits |
| UI toolkit | UIKit and AppKit, 14 SwiftUI files | Kotlin with Data Binding and kapt; no Compose |
| Tunnel process | Separate Network Extension; IPC message types 0 to 9 | `GoBackend.VpnService` in the app's own process |
| wireguard-go | February 2023 snapshot | May 2025 snapshot |
| Go bridge | 2,660 lines, 27 exports | 227 lines, 6 exports |
| Config storage | Keychain items referenced from system VPN preferences | Plaintext `.conf` files in the app's files directory; no Keystore |
| Config dialect additions | `ExcludedIPs`, `ExcludeLocalNetwork`, `[OnDemand]` sections | `IncludedApplications`, `ExcludedApplications` |
| Unknown keys or sections | Rejected | Rejected |
| Network change handling | `NWPathMonitor`: pause and resume, socket bump, grace periods | None. No `ConnectivityManager` use; `setUnderlyingNetworks(null)` |
| Automatic connection | OS on-demand rules | System always-on VPN; app restores the last tunnel |
| Simultaneous tunnels | One | One with the Go backend; several with the root kernel backend |
| Minimum OS | iOS 15, macOS 12 | API 24 (Android 7.0) |
| Tests and CI | Go tests, 4 Swift test files, macOS build workflow, Linux typecheck | 10 config-parser tests; no CI |

Two rows shape the port more than the rest. The in-process backend removes the whole IPC and provider-configuration layer that iOS needs. The two config dialects reject each other today: a `.conf` exported from one app with its extensions fails to import in the other.

## What transfers nearly as-is

The Go bridge, its wire protocols and the server component carry over as code: about 2,700 lines, 7% of the fork-authored source. They hold the three mechanisms that were hardest to get right on iOS.

| Component | Lines | iOS source | What Android needs |
| --- | --- | --- | --- |
| Handle registry, stats parser, probe protocol | 230 + 311 tests | `handles.go`, `stats.go`, `probeproto.go` | Nothing. Already untagged and tested on Linux. |
| Background probe and hot spare (null tun, swappable tun, promote) | 351 | `probe-apple.go` | JNI exports; `VpnService.protect()` on the probe device's sockets. |
| Tunnel-in-tunnel (piped bind, piped tun, IP/UDP wrap) | 476 | `tit-apple.go` | JNI exports; `protect()` on the outer device's sockets. |
| Warm spare (dual-path bind, keepalives, quality probes, EIM self-test) | 923 | `warmspare.go`, `warmspare-export.go` | Swap `IP_BOUND_IF` for `android_setsocknetwork(net_handle_t, fd)` from the NDK. The rest is unchanged. |
| Echo responder | 199 + 156 tests | `server/echo-responder/` | Nothing. One server process serves both clients. |
| Config hot-swap and socket bump | part of `api-apple.go` | `wgSetConfig`, `wgBumpSockets` | Android exports only `wgTurnOn`, `wgTurnOff`, `wgGetSocketV4`, `wgGetSocketV6`, `wgGetConfig`, `wgVersion`. Both calls have to be added. |

### Two prerequisites

1. **Close the wireguard-go version gap.** iOS pins the February 2023 snapshot (`v0.0.0-20230209153558`). Android pins May 2025 (`v0.0.0-20250521234502`), which is after wireguard-go moved `tun.Device` and `conn.Bind` to batched reads and writes. Every custom device and bind in the fork (`swappableTunDevice`, `nullTunDevice`, `pipedTunDevice`, `pipedBind`, `dualPathBind`) is written against the old single-packet signatures. Bump iOS first; it needs the update anyway and has devices to test on.
2. **Extract one Go module both repos import.** The split already exists in spirit: OS-independent logic in untagged files, cgo exports in `*-apple.go`. Move the core into its own module and keep two thin export files, cgo for Apple and JNI for Android. `go vet` and `go test -race` on Linux then cover both platforms.

### The swappable tun matters more on Android

On iOS, `setTunnelNetworkSettings` changes addresses, routes and DNS while the utun fd stays the same, so `swappableTunDevice` is used only for hot spare promotion. On Android every such change means a new `VpnService.Builder.establish()` and a new tun fd. Swapping that fd into the running device keeps the Noise session alive across any config switch. Upstream Android tears the tunnel down and brings it back up instead.

## What transfers as design

Two groups sit here. The first is logic with no Apple framework in it, which translates to Kotlin file by file. The second is plumbing that has to be rebuilt on Android APIs, usually in less code.

### Translate: platform-free logic (about 8,000 lines)

| Swift source | Lines | Notes for the Kotlin version |
| --- | --- | --- |
| `ConnectionHealthMonitor.swift` | 1,341 | Imports Foundation only. Reaches the tunnel through the 9-method `FailoverAdapterProtocol`. Serial queue and timers become one single-threaded coroutine dispatcher. |
| `FailoverSettings`, `WarmSpareSettings`, `PathPolicy` | 304 | Data classes. Keep the JSON key names so settings and group exports stay interchangeable. |
| `OnDemandRule.swift` | 584 | Model, `[OnDemand]` parsing and writing, quote handling, unreachable-rule analysis. |
| `UAPI`, `UapiRuntimeSnapshot` | 190 | Android's `Statistics` parser reads only bytes and handshake time. |
| `PathController.swift` | 394 | Warming and flip state machine. `NWPathMonitor` inputs become `NetworkCallback` events. |
| Group models (`FailoverGroup*`, `TunnelInTunnelGroup*`, `TunnelGroupKind`) | 596 | Plain Codable types. |
| Speed test (`Iperf3Client`, HTTP client, engine, stores) | 1,821 | The iperf3 control-channel state machine translates. Sockets move from Network framework to NIO channels. |
| `ConnectionDiagnosticsModel.swift` | 998 | Section builder over a JSON payload; the payload's producers change. |
| Session history | 280 | iOS disconnect reasons map to a shorter Android list. |
| Map scene, endpoint locations, generated map data | 1,552 | `generate-map-data.py` gains a Kotlin emitter. |

The constants are part of what transfers: the 150-second hot-spare freshness window, the `min(1.5ⁿ, 4)` adaptive multiplier, the 30-minute decay, anti-flap timing. They were tuned on real networks and are not Apple-specific.

### Redesign: same behaviour, Android APIs (about 7,100 lines on iOS)

| iOS piece | Android approach |
| --- | --- |
| `WireGuardAdapter` (1,436 lines) | Extend `GoBackend`. A config switch is a new `establish()`, a tun swap and `wgSetConfig`. |
| `PacketTunnelProvider` and IPC handlers (1,239) | The engine lives in `GoBackend.VpnService`. IPC messages become method calls and observable state. |
| Group CRUD on `NETunnelProviderManager`, keychain references (about 2,900) | A JSON file per group beside the `.conf` files. No per-group system object, no reference migration. |
| Excluded routes via system `excludedRoutes` | `Builder.excludeRoute()` on API 33+. Below that, subtract the ranges from the routes added for `AllowedIPs`. |
| `LocalNetwork` and the `sysctl` routing-table dump (625) | `LinkProperties` of the underlying network: link addresses, routes, DNS, MTU. |
| `CaptivePortalDetector` and the sign-in sheet | Read `NET_CAPABILITY_CAPTIVE_PORTAL` and `NET_CAPABILITY_VALIDATED`. Android runs its own sign-in flow. The monitor's `networkBlocked` holding state ports unchanged. |
| Cellular path for warm spare | `requestNetwork` with `TRANSPORT_CELLULAR` keeps the radio up; `Network.getNetworkHandle()` goes to Go in place of the interface index. |
| Local notifications from the extension | Notification channels, plus the ongoing notification a foreground service needs. |

## What does not transfer

The UI layer and a handful of Apple-specific mechanisms stay behind. Only one of them leaves a functional gap on Android.

| iOS work | Why it stays | Android position |
| --- | --- | --- |
| UIKit, AppKit and SwiftUI screens (20,300 lines) | Toolkit-bound | Rewrite. New screens can use Compose alongside the existing Data Binding views. |
| `NEOnDemandRule` mapping and OS-side evaluation | iOS evaluates rules itself, with the app not running | No OS evaluator. The app must watch networks and act. This is the functional gap. |
| `EvaluateConnection` rules (per-domain) | Relies on the OS seeing DNS lookups | No equivalent. Parse and keep the rule, mark it unsupported. |
| Provider IPC, `providerConfiguration` keys, keychain persistent references | Exist because the tunnel is another process | Not needed. |
| iOS offline pause and resume of the Go backend, macOS socket bump | Apple socket semantics | Protected sockets follow the system default network. Android already calls `DisableSomeRoamingForBrokenMobileSemantics`. |
| iPhone Duo fold layout, UIScene migration | Apple hardware and SDK rules | Jetpack WindowManager covers foldables if wanted. |
| `.mobileconfig` profiles | Apple MDM format | Android has managed restrictions; upstream ships one (`disable_config_export`). |
| macOS status item, login item, App Store update detection | macOS only | None. |
| WidgetKit status widget (402 lines) | Toolkit-bound | A Glance app widget, written fresh. |
| Linux Swift typecheck scripts, XcodeGen | Workarounds for building Apple code off a Mac | Android builds on Linux directly. |
| WKWebView captive portal sign-in | iOS gives the app no system flow | The system handles sign-in. |

## Feature by feature

Every fork feature can reach Android except per-domain `EvaluateConnection` rules. Effort is a rough estimate for one developer: S is under a week, M is one to three weeks, L is a month or more.

| iOS feature | Android today | Effort | How it lands on Android |
| --- | --- | --- | --- |
| Config dialect (`ExcludedIPs`, `ExcludeLocalNetwork`, `[OnDemand]`) | Parser throws on each | S | Extend `com.wireguard.config`; add test fixtures shared with iOS. |
| In-place config swap | Tunnel goes down and up on any change | M | `wgSetConfig` export, tun swap, a `GoBackend` update path. Useful on its own for config edits. |
| Failover groups | Absent | L | Kotlin monitor, group model, list and editor UI. |
| Confirmation, adaptive sensitivity, blocked-network hold | Absent | S | Arrives with the monitor. Path events come from `NetworkCallback`. |
| Background probes and hot spare | Absent | M | Go code reused; probe sockets need `protect()`. |
| Excluded routes | Peer editor has an "Exclude private IPs" toggle that rewrites `AllowedIPs` | S | `excludeRoute()` on API 33+, route subtraction below. |
| Connection details | Per-peer bytes and handshake time | M | Same section model; data from `LinkProperties`, `NetworkCapabilities` and UAPI. |
| Tunnel-in-tunnel | Absent | M | Go code reused; group UI shared with failover. |
| Warm spare cellular | Absent | L | Go bind plus `PathController`; needs carrier testing and a battery measurement. |
| On-demand rules | System always-on VPN only | L | New evaluator service. SSID matching needs location permission, including background location. |
| Override and restore of on-demand | Not applicable | S | Falls out of an app-owned evaluator. |
| Session history | Absent | S | Translate store and list screens. |
| Failover and disconnect notifications | No notifications at all | S | Notification channels. |
| Public IP discovery | Absent | S | One HTTP call on connect. |
| Speed test | Absent | M | Kotlin iperf3 client. Android can also bind a run to the underlying network, giving with-VPN and without-VPN figures while the tunnel stays up. |
| Status widget | Quick Settings tile only | S | Glance widget reading the same state. |
| Map Home | Absent | L | Compose Canvas renderer. Pin-drop needs a map SDK; city search does not. |
| Captive portal sign-in sheet | System handles it | None | Not needed. |
| Spotlight indexing, home screen quick actions | Absent | S | Dynamic app shortcuts for recent tunnels. |

## Android features worth bringing to iOS and macOS

Four Android features are worth porting, one deserves an evaluation, and the rest are tied to Android itself.

| Android feature | iOS today | Verdict | iOS approach |
| --- | --- | --- | --- |
| Automation intents: `SET_TUNNEL_UP`, `SET_TUNNEL_DOWN`, `REFRESH_TUNNEL_STATES`, behind an opt-in setting and a permission | No App Intents. Only home screen quick actions and Spotlight. | Port | App Intents on iOS 16+ (the app targets 15, so behind `#available`): connect, disconnect, toggle, get status. Add fork-specific ones such as switching a failover group's member. This brings Shortcuts automations, Siri and Focus filters. |
| Quick Settings tile for the last-used tunnel | Home screen widget in two sizes | Port | A Control Center and Lock Screen control (`ControlWidget`, iOS 18+) built on the toggle intent. |
| QR import from an image file | Camera scan only on iOS; none on macOS | Port | Vision barcode detection on a picked or dropped image. Gives macOS a QR path and works in the simulator. |
| `IncludedApplications`, `ExcludedApplications` | Parser rejects both keys | Tolerate | iOS offers per-app VPN only through MDM. Keep the keys through import and export so one `.conf` works on both apps. |
| Kill switch: Android blocks the unrouted address family on full-tunnel configs, and the system offers "Block connections without VPN" | `includeAllNetworks` is not used anywhere | Evaluate | An opt-in per-tunnel setting. Check its interaction with `ExcludeLocalNetwork`, captive portal handling and background probes before exposing it. |
| Managed restriction `disable_config_export` | No managed app configuration | Optional | Read the same key from managed app configuration and gate export and key reveal. |
| Parser tests with `.conf` fixture files | Swift tests for on-demand rules, UAPI, settings | Share | One fixture directory used by both test suites, covering both dialects. |
| "Exclude private IPs" toggle | `ExcludeLocalNetwork`, which tracks the real local subnets | Skip | iOS already does this more precisely. |
| Root kernel backend, multiple live tunnels, tools installer, self-updating APK, restore on boot | Not possible or not needed | Skip | Platform-bound. |
| Android TV interface | No tvOS target | Skip for now | tvOS supports packet tunnel providers from version 17, but that is a new product, not a port. |

Biometric gating of key reveal, zip import and export, the log viewer and DNS search domains exist on both sides already.

## Recommended order

Build the shared Go module and the in-place config swap first; every tunnel feature after them reuses both.

```mermaid
flowchart TD
    subgraph P1["1. Foundation (both repos)"]
        bump["Bump wireguard-go<br/>iOS first, batched I/O"] --> module["Shared Go module<br/>cgo and JNI export files"]
        dialect["Config dialect<br/>both parsers, fixtures"]
    end
    subgraph P2["2. Core (Android)"]
        callbacks["Network callbacks<br/>path and captive events"] --> failover["Failover groups<br/>Kotlin monitor, group UI"]
        swap["In-place config swap<br/>tun swap + wgSetConfig"] --> failover
    end
    subgraph P3["3. Go-backed (Android)"]
        tit["Tunnel-in-tunnel<br/>shares the group UI"]
        probes["Probes and hot spare<br/>failover with no handshake"]
        routes["Routes and details<br/>excluded IPs, diagnostics"]
    end
    subgraph P4["4. New design (Android)"]
        warm["Warm spare cellular<br/>carrier and battery tests"]
        ondemand["On-demand evaluator<br/>app-owned rule engine"] --> override["Override and restore<br/>needs the evaluator"]
    end
    subgraph P5["5. Extras (any time after Core)"]
        speed["Speed test<br/>Kotlin iperf3 client"]
        widget["Widget and history<br/>plus notifications"]
        map["Map Home<br/>Compose renderer"]
    end
    subgraph IOS["iOS in parallel (no dependency)"]
        intents["App Intents<br/>Shortcuts, Siri, Focus"] --> control["Control Center toggle<br/>built on the intent"]
        qr["QR from image<br/>and keep Android keys"]
    end
    P1 -->|"gate: iOS beta stable on current wireguard-go"| P2
    P2 -->|"gate: a group fails over on a real device"| P3
    P3 -->|"gate: background model for on-demand decided"| P4
    P2 --> P5
```

Phases run top to bottom and each gate is the condition for starting the next. Within Core, network callbacks and the config swap both feed failover groups. The config dialect work in phase 1 has no dependency on the Go work and unblocks excluded routes and the on-demand evaluator later. The iOS items can start at any point.

Phase 2 is also the first point where Android users see something new: failover groups, and config edits that no longer drop the tunnel.

## Risks and open questions

Three decisions should be made before code is written; the rest are risks to test early.

### Decisions

- **Failover engine in Kotlin or in Go.** A Go engine would be one implementation for both apps, testable on Linux. A Kotlin one is easier to debug and sits next to the Android APIs it calls most. Recommendation: Kotlin for the first Android release, with scenario tests written as data files both platforms can replay, and revisit Go once both engines are stable.
- **How on-demand runs in the background.** Android limits background starts, so an app-owned evaluator realistically needs a persistent foreground service with a notification, or a dependency on the system's always-on VPN setting. The choice shapes the feature's UI and its Play Store review.
- **Toolkit for new Android screens.** Upstream uses Data Binding with the legacy kapt plugin. Recommendation: write new screens in Compose and leave existing ones alone, which keeps rebases onto upstream cheap.

### Risks to test early

- **wireguard-go bump on iOS.** The beta picks up two years of upstream changes at once. Measure Network Extension memory and rerun the hot-spare promotion and tunnel-in-tunnel paths, which the 2026-06-10 audit found fragile.
- **Socket routing for extra devices.** Probe devices, the outer tunnel-in-tunnel device and the cellular socket must all bypass the VPN. Confirm `protect()` and network binding behave with "Block connections without VPN" switched on.
- **Cellular hold.** Requesting the cellular network while on Wi-Fi keeps the radio awake. Measure battery and data use before making warm spare a default.
- **SSID access.** Reading the Wi-Fi name needs fine location, and background location for rules that fire while the app is closed. Users and Play review both see that request.
- **API levels.** `excludeRoute()` needs API 33 and the app supports API 24, so the route-subtraction fallback is required, not optional.
- **Upstream drift.** Keep Android changes additive (new classes, a `GoBackend` subclass or sibling) so upstream updates apply as rebases with few conflicts.
- **Licences.** The fork's Go files are MIT, nearly all of its Swift files are GPL-3.0-or-later, and the Android repo is Apache-2.0. The shared Go module and the Kotlin translations need a stated licence.
- **Android project hygiene.** The repo has no CI, and this checkout's submodules (`wireguard-tools`, `elf-cleaner`) are not initialised. Add a build workflow before the first feature lands.
