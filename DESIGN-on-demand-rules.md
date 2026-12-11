# On-Demand Rules: Exposing the Full NEOnDemandRule Model

Status: proposal. Nothing here is implemented yet.

## Problem Statement

On-demand today is a fixed set of presets (`ActivateOnDemandOption`): Wi-Fi and/or the other interface (cellular on iOS, Ethernet on macOS), optionally narrowed to "only these SSIDs" or "except these SSIDs". The presets expand to two or three `NEOnDemandRule`s, and `ActivateOnDemandOption.create(from:)` reverses that by counting rules and matching their shape; anything it does not recognise is logged and read back as `.off`.

The system supports considerably more than that. Things people ask for that the presets cannot express:

- "Stay off on my home network, but recognise it by its DNS server, not just its SSID" (another network with the same name does not have my resolver).
- "Disconnect on the office network, identified by its DNS search domain."
- "On this SSID, leave the tunnel in whatever state I put it in" (`Ignore`).
- "Bring the tunnel up only when something looks up `*.corp.example.com`" (per-domain evaluation).

Rules also live only on the `NETunnelProviderManager`, so they do not travel with an exported config, a zip archive, or the macOS text editor.

## What the System Offers

Every rule is an `NEOnDemandRule` subclass that fixes its action [[Apple; NEOnDemandRule](https://developer.apple.com/documentation/networkextension/neondemandrule)]:

| Class | Action |
|---|---|
| `NEOnDemandRuleConnect` | Start the VPN |
| `NEOnDemandRuleDisconnect` | Stop the VPN and keep it stopped |
| `NEOnDemandRuleIgnore` | Leave the VPN in its current state |
| `NEOnDemandRuleEvaluateConnection` | Decide per connection, by destination domain |

Match conditions, all optional, are ANDed within a rule; a list condition matches if any element does:

| Property | Matches |
|---|---|
| `interfaceTypeMatch` | `.any`, `.wiFi`, `.cellular` (iOS), `.ethernet` (macOS) |
| `ssidMatch` | Current Wi-Fi SSID |
| `dnsSearchDomainMatch` | The network's DNS search domains (leading `*.` wildcard allowed) |
| `dnsServerAddressMatch` | The network's DNS server addresses |
| `probeURL` | An HTTP(S) URL that must return 200 for the rule to match |

Rules are evaluated in order on every network change; the first one that matches wins.

`NEOnDemandRuleEvaluateConnection` carries `connectionRules: [NEEvaluateConnectionRule]`, each with `matchDomains`, an action (`.connectIfNeeded` or `.neverConnect`), and for connect-if-needed optional `useDNSServers` and `probeURL`: if those servers cannot resolve the name, or the probe fails, the VPN starts.

The same vocabulary appears in configuration profiles (`OnDemandRules` with `Action`, `InterfaceTypeMatch`, `SSIDMatch`, `DNSDomainMatch`, `DNSServerAddressMatch`, `URLStringProbe`, `ActionParameters`), which is useful precedent for naming.

## Conf File Syntax

### A repeated `[OnDemand]` section

One section per rule, evaluated in file order, mirroring how `[Peer]` repeats:

```
[Interface]
PrivateKey = …
Address = 10.7.0.2/32

[Peer]
PublicKey = …
Endpoint = vpn.example.com:51820
AllowedIPs = 0.0.0.0/0, ::/0

# Home: recognised by SSID *and* by the router's resolver
[OnDemand]
Action = Disconnect
Interface = WiFi
SSID = Home, Home-5G
DNSServer = 192.168.50.1

# Office: leave it however I set it
[OnDemand]
Action = Ignore
DNSSearchDomain = corp.example.com

# Everywhere else
[OnDemand]
Action = Connect
```

Keys:

| Key | Values | Notes |
|---|---|---|
| `Action` | `Connect`, `Disconnect`, `Ignore`, `Evaluate` | Required. Case-insensitive. |
| `Interface` | `Any`, `WiFi`, `Cellular`, `Ethernet`, `NonWiFi` | Default `Any`. `NonWiFi` means cellular on iOS, Ethernet on macOS, the same mapping the presets use today, so a config stays portable between the two apps. |
| `SSID` | list | Multiple lines allowed, like `Address`. SSIDs containing commas need a quoting rule (see open questions). |
| `DNSSearchDomain` | list | |
| `DNSServer` | list of IP addresses | |
| `ProbeURL` | URL, or `none` | Omitted on a `Connect` rule: the captive-portal probe is added automatically, as today (`DESIGN-captive-portal-handling.md`). `none` turns that off. |

Per-domain evaluation, only valid with `Action = Evaluate`:

| Key | Becomes |
|---|---|
| `ConnectDomains` | one `NEEvaluateConnectionRule(.connectIfNeeded)` |
| `NeverConnectDomains` | one `NEEvaluateConnectionRule(.neverConnect)` |
| `DomainDNSServer` | `useDNSServers` on the connect-if-needed rule |
| `DomainProbeURL` | `probeURL` on the connect-if-needed rule |

```
[OnDemand]
Action = Evaluate
ConnectDomains = *.corp.example.com, intranet.example.com
NeverConnectDomains = www.example.com
DomainDNSServer = 10.0.0.53
```

That covers one connect-if-needed and one never-connect list per rule, which is every profile I have seen. The API allows more; if that turns out to matter, a later `[OnDemandDomains]` sub-section following an `Evaluate` rule can carry them without changing the keys above.

### Why a section and not `[Interface]` keys

Each rule has several fields, and order matters. Flattening that into `[Interface]` (`OnDemand1Action = …`) is unreadable, and the parser already handles a repeated section.

### Compatibility

Other WireGuard clients and `wg setconf` reject unknown sections, the same situation as `ExcludedIPs` / `ExcludeLocalNetwork`. A config with `[OnDemand]` sections is WGnext-only. If that becomes a problem for people sharing configs, an "Export for other clients" option that strips WGnext keys and sections would cover both features.

## Model

`Sources/Shared/Model/OnDemandRule.swift`, plain Swift with no NetworkExtension import, so the Linux typecheck script and `WireGuardKitTests` reach it:

```swift
struct OnDemandRule: Codable, Equatable {
    enum Action: String, Codable { case connect, disconnect, ignore, evaluate }
    enum InterfaceType: String, Codable { case any, wiFi, cellular, ethernet, nonWiFi }
    enum Probe: Codable, Equatable { case automatic, none, url(URL) }

    var action: Action
    var interfaceType: InterfaceType = .any
    var ssids: [String] = []
    var dnsSearchDomains: [String] = []
    var dnsServers: [String] = []
    var probe: Probe = .automatic

    // action == .evaluate only
    var connectDomains: [String] = []
    var neverConnectDomains: [String] = []
    var domainDNSServers: [String] = []
    var domainProbeURL: URL?
}
```

`TunnelConfiguration` gains `onDemandRules: [OnDemandRule]?`. `nil` means the text has no `[OnDemand]` section; `[]` cannot come from parsing and is not written.

The extension parses the same text through the shared parser. It ignores `onDemandRules`; nothing in the adapter or UAPI generation changes.

Conversion to and from `NEOnDemandRule` lives in the app target (`Sources/WireGuardApp/Tunnel/OnDemandRule+NetworkExtension.swift`). The reverse conversion is general, one rule to one rule, so the count-based matcher in `create(from:)` goes away. A rule whose interface type the platform lacks (`Cellular` on macOS, `Ethernet` on iOS) is dropped when converting, with a log line and an editor warning.

`ActivateOnDemandOption` stays as the simple-mode model. It gets an `expandedRules: [OnDemandRule]` and `init?(rules:)` that succeeds only when a rule list equals some preset's expansion. That check decides which editor the UI shows.

## Source of Truth

The rules go in the config text, and the manager's `onDemandRules` is derived from it on every save.

- Export, zip archives, QR codes and the macOS text editor then carry rules with no extra work.
- `isOnDemandEnabled` (the armed/disarmed switch, the yellow state in the tunnels list and the Map Home standby state) stays on the manager and never goes in the text. Whether a tunnel is switched on is device state, not configuration.

Migration: existing tunnels have rules on the manager and none in the text. When an editor opens such a tunnel, it takes `configuration.onDemandRules ?? reverse(manager.onDemandRules)`; saving writes both. Tunnels nobody edits keep working unchanged, because the manager already holds their rules. Export uses the same fallback, so an exported old tunnel includes its rules.

Import: a config with `[OnDemand]` sections installs the rules disarmed. `TunnelsManager.add` already leaves `isOnDemandEnabled` false for a new manager; it needs to stay that way, so opening a file someone sent you never starts a tunnel by itself. The import confirmation should mention that the config includes on-demand rules.

## Groups

Failover and tunnel-in-tunnel groups store `OnDemandActivation` (the simple model) in their provider configuration. It gains an optional `rules: [OnDemandRule]` with `decodeIfPresent`, so older groups decode unchanged and keep using the presets.

A member's own `[OnDemand]` sections have no effect while it runs inside a group: the group's manager is the one the system evaluates. The group editors should say so if a member has rules.

## Interactions With Existing Features

- **Warm spare** requires "Always On" (`supportsWarmSpare`, currently `anyInterface(.anySSID)`). Re-expressed as: exactly one rule, `Connect`, `Interface = Any`, no other conditions. Anything else disables warm spare, as today.
- **Captive portal probe** stays automatic on `Connect` rules unless the rule sets its own `ProbeURL` or `ProbeURL = none`.
- **Ignore** makes "armed but idle" also cover "armed and connected, left alone". The list switch and the Map Home standby state already read the connection status, so they show the right thing.
- **Multiple on-demand tunnels (F2)** in `DESIGN-multiple-on-demand-tunnels.md`: richer rules make it harder to predict which of several armed tunnels the system will start. F2's overlap warnings would need to compare rule lists instead of presets; a conservative first version can warn whenever two armed tunnels both have custom rules.

## UI

Simple mode stays the default. The existing controls (Wi-Fi / cellular or Ethernet / SSID list) are shown whenever the rule list matches a preset expansion.

- **Detail views** (both platforms): a "Custom rules" summary when the list is not a preset, one plain-language line per rule: "Wi-Fi “Home”, “Home-5G” with DNS 192.168.50.1: disconnect".
- **iOS editor**: an "Advanced rules…" row under On-Demand opens an ordered list (add, delete, drag to reorder) and a per-rule editor: action, interface, SSIDs (reusing `SSIDOptionEditTableViewController`'s list and its "add current SSID"), search domains, DNS servers, probe URL, and the domain lists for `Evaluate`. Converting from simple mode seeds the list with the preset's expansion so nothing is lost.
- **macOS editor**: the text is already the editor. `ConfTextStorage` and the highlighter learn the section and keys. `OnDemandWiFiControls` shows "Custom rules (edit in the text)" when the list is not a preset, plus a button that writes the current preset's expansion into the text as a starting point.
- **Editor warnings**: rules after a catch-all that can never match; a platform-specific interface type on the wrong platform; `Evaluate` keys on a non-`Evaluate` rule.

## Testing

- `WireGuardKitTests`: parse/serialise round trips; every `ActivateOnDemandOption` preset → rules → `init?(rules:)` returns the same preset; malformed sections (unknown action, `ConnectDomains` on a `Connect` rule, bad IP in `DNSServer`) are rejected with a useful error.
- NetworkExtension conversion needs Xcode: manager rules → model → manager rules is identity for every preset.
- Device: home SSID + DNS server match, a same-named hotspot without that resolver, `Ignore` on a network while connected and while idle, cellular ↔ Wi-Fi transitions, and `Evaluate` with a split-horizon domain.

## Phases

1. Model, parser and serialiser, tests, NetworkExtension conversion, migration fallback, read-only summaries in detail views. `Connect`, `Disconnect`, `Ignore` with every match condition. macOS users can write rules in the text editor from this phase on.
2. iOS advanced rule editor; macOS controls' custom-rules state and highlighting.
3. Group `OnDemandActivation.rules` and group editors.
4. `Evaluate`, after device testing. The API accepts it on a tunnel provider manager, but it depends on the system resolver triggering the VPN, and there are forum reports of DNS-triggered on-demand behaving differently across apps on macOS [[Apple Developer Forums; 2023](https://developer.apple.com/forums/thread/737122)]. It should not ship until it has been seen working on both platforms.

## Open Questions

1. **No rule matches.** What the system does when none of the rules match should be confirmed on device. Until then the editor should nudge toward ending with a catch-all, which every preset already does.
2. **SSID quoting.** SSIDs can contain commas and leading/trailing spaces. Options: allow one `SSID =` line per name without splitting on commas, or support double quotes. The first is simpler and fits "multiple lines allowed".
3. **`NonWiFi`.** Keep the portable alias, or require configs to say `Cellular` / `Ethernet` explicitly and drop rules that do not apply?
4. **Text as source of truth.** The alternative is keeping rules only on the manager and injecting them at export time. That avoids touching the shared parser but leaves the macOS text editor unable to edit rules, and keeps two representations in sync by hand. This proposal takes the text.
