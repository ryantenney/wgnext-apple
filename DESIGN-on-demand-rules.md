# On-Demand Rules: Exposing the Full NEOnDemandRule Model

Status: phases 1, 2 and 3 implemented (see Phases). Not yet built in Xcode or tested on a device.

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
| `Action` | `Connect`, `Disconnect`, `Ignore`, `EvaluateConnection` | Required. Case-insensitive. The same four values as a configuration profile's `Action`. |
| `Interface` | `Any`, `WiFi`, `Cellular`, `Ethernet`, `NonWiFi` | Default `Any`. `NonWiFi` means cellular on iOS, Ethernet on macOS, the same mapping the presets use today, so a config stays portable between the two apps. |
| `SSID` | list | Multiple lines allowed, like `Address`. Names containing `,`, `#`, `"` or edge whitespace must be quoted (see SSIDs and quoting). |
| `DNSSearchDomain` | list | |
| `DNSServer` | list of IP addresses | |
| `ProbeURL` | URL, or `none` | Omitted on a `Connect` rule: the captive-portal probe is added automatically, as today (`DESIGN-captive-portal-handling.md`). `none` turns that off. |

Per-domain evaluation, only valid with `Action = EvaluateConnection`:

| Key | Becomes |
|---|---|
| `ConnectDomains` | one `NEEvaluateConnectionRule(.connectIfNeeded)` |
| `NeverConnectDomains` | one `NEEvaluateConnectionRule(.neverConnect)` |
| `DomainDNSServer` | `useDNSServers` on the connect-if-needed rule |
| `DomainProbeURL` | `probeURL` on the connect-if-needed rule |

```
[OnDemand]
Action = EvaluateConnection
ConnectDomains = *.corp.example.com, intranet.example.com
NeverConnectDomains = www.example.com
DomainDNSServer = 10.0.0.53
```

That covers one connect-if-needed and one never-connect list per rule, which covers the usual split-DNS setup. The API allows more; if that turns out to matter, a later `[OnDemandDomains]` sub-section following an `EvaluateConnection` rule can carry them without changing the keys above.

### SSIDs and quoting

An SSID is up to 32 bytes of nearly anything, and the existing line parser (`TunnelConfiguration+WgQuickConfig.swift`) damages three kinds of name before any key-specific code sees them:

- `#` starts a comment anywhere on a line, so `SSID = Café #2` arrives as `Café`.
- Values are trimmed, so leading and trailing spaces are lost.
- Repeated lines for a multi-entry key are joined with `,` and split later, so neither commas inside a value nor one-name-per-line keeps `Joe's, upstairs` intact.

So `[OnDemand]` values use double-quoted strings where needed:

```
SSID = Home, "Joe's, upstairs", "Café #2", " leading space"
```

- Inside quotes, `\"` and `\\` are the only escapes; everything else is literal.
- While the parser is in an `[OnDemand]` section, comment stripping skips `#` inside quotes, and list splitting (including the join of repeated lines) is quote-aware. `[Interface]` and `[Peer]` parsing does not change, so wg-quick semantics for existing keys stay as they are.
- The serialiser quotes a value only when it has to, so ordinary names round-trip as written.
- The macOS highlighter (`highlighter.c`) needs the same quote awareness, or it will colour the rest of `"Café #2"` as a comment.
- `NEOnDemandRule.ssidMatch` takes `[String]`, so SSIDs that are not valid UTF-8 cannot be matched by the system at all; the syntax does not need to represent them.

The same quoting applies to every list key in the section. It only matters in practice for SSIDs; domains and IP addresses cannot contain these characters.

### Where the syntax comes from

Little of this is inherited. Neither wg-quick, the upstream WireGuard apps, nor this repo has any on-demand syntax in config files today; on-demand has only ever lived on the `NETunnelProviderManager`. What is borrowed, and from where:

| Piece | Source |
|---|---|
| Sections, `Key = value`, case-insensitive keys, comma lists, repeated lines for list keys, `#` comments | wg-quick format as this repo's parser implements it |
| Being WGnext-only and rejected by other clients | Precedent set by `ExcludedIPs` / `ExcludeLocalNetwork` |
| Rule order, first match wins, conditions ANDed | `NEOnDemandRule` semantics |
| `Action` values `Connect` / `Disconnect` / `Ignore` / `EvaluateConnection`; `Interface` values `WiFi` / `Cellular` / `Ethernet` | Configuration profile `OnDemandRules` [[Apple; Device Management](https://developer.apple.com/documentation/devicemanagement/vpn/vpn-data.dictionary/ondemandruleselement)] |
| Key names `SSID`, `DNSSearchDomain`, `DNSServer`, `ProbeURL` | New. Shortened from the profile's `SSIDMatch`, `DNSDomainMatch`, `DNSServerAddressMatch`, `URLStringProbe` (see alternatives) |
| `Interface = NonWiFi` | New spelling of this app's existing preset mapping (`nonWiFiInterfaceType`) |
| Automatic captive-portal probe on `Connect` | This app's existing behaviour |
| `ConnectDomains` / `NeverConnectDomains` / `DomainDNSServer` / `DomainProbeURL` | New. A flattening of the profile's `ActionParameters` array (`Domains`, `DomainAction`, `RequiredDNSServers`, `RequiredURLStringProbe`) |
| Quoted values | New; nothing in wg-quick quotes |

### Why a section and not `[Interface]` keys

Each rule has several fields, and order matters. Flattening that into `[Interface]` (`OnDemand1Action = …`) is unreadable, and the parser already handles a repeated section.

### Compatibility

Other WireGuard clients and `wg setconf` reject unknown sections, the same situation as `ExcludedIPs` / `ExcludeLocalNetwork`. A config with `[OnDemand]` sections is WGnext-only. Older builds of this app reject it too: the parser throws `invalidLine` on any section header other than `[Interface]` and `[Peer]`, so a file exported from a new build fails to import on an old one rather than silently dropping its rules. If that becomes a problem for people sharing configs, an "Export for other clients" option that strips WGnext keys and sections would cover both features.

## Model

`Sources/WireGuardKit/OnDemandRule.swift`, plain Swift with no NetworkExtension import, so the Linux typecheck script and `WireGuardKitTests` reach it. It lives in WireGuardKit rather than `Shared/Model` because `TunnelConfiguration`, which holds the rules, is a WireGuardKit type. The quote-aware comment stripping and list splitting live here too, so the tests cover them without the C key code the full parser needs:

```swift
struct OnDemandRule: Codable, Equatable {
    enum Action: String, Codable { case connect, disconnect, ignore, evaluateConnection }
    enum InterfaceType: String, Codable { case any, wiFi, cellular, ethernet, nonWiFi }
    enum Probe: Codable, Equatable { case automatic, none, url(URL) }

    var action: Action
    var interfaceType: InterfaceType = .any
    var ssids: [String] = []
    var dnsSearchDomains: [String] = []
    var dnsServers: [String] = []
    var probe: Probe = .automatic

    // action == .evaluateConnection only
    var connectDomains: [String] = []
    var neverConnectDomains: [String] = []
    var domainDNSServers: [String] = []
    var domainProbeURL: URL?
}
```

`TunnelConfiguration` gains `onDemandRules: [OnDemandRule]?`. `nil` means the text has no `[OnDemand]` section; `[]` cannot come from parsing and is not written.

The extension parses the same text through the shared parser. It ignores `onDemandRules`; nothing in the adapter or UAPI generation changes.

Conversion to and from `NEOnDemandRule` lives in the app target (`Sources/WireGuardApp/Tunnel/OnDemandRule+NetworkExtension.swift`). The reverse conversion is general, one rule to one rule, so the count-based matcher in `create(from:)` is gone. A rule whose interface type the platform lacks (`Cellular` on macOS, `Ethernet` on iOS) is dropped when converting, with a log line. Reading a system rule back gives the platform's non-Wi-Fi interface as `NonWiFi` and the captive-portal probe as automatic.

`ActivateOnDemandOption` stays as the simple-mode model. It has `expandedRules: [OnDemandRule]?` and `init?(rules:)`, which succeeds only when a rule list equals some preset's expansion; `apply(on:)` now goes through the same conversion as `[OnDemand]` sections, so presets produce exactly the rules they always did. Matching ignores the difference between `Cellular`/`Ethernet` and `NonWiFi`, and between no probe and the automatic probe on `Connect` rules: tunnels saved before the captive-portal probe existed have Connect rules without one, and must still read as presets. `TunnelContainer.customOnDemandRules` is the saved rule list when no preset matches; that decides whether views show the simple controls or the rules.

## Source of Truth

Rules written as `[OnDemand]` sections live in the config text, and the manager's `onDemandRules` is derived from them on every save (`TunnelsManager.applyOnDemandRules`). A config without sections keeps today's behaviour: the simple settings are applied to the manager and nothing is written into the text.

- Export, zip archives, QR codes and the macOS text editor carry sections with no extra work.
- The simple presets are not written into the text. Exports of tunnels that only use the presets stay exactly as they are today, so they still import into other WireGuard clients.
- A save that changes only `[OnDemand]` sections updates the system rules without restarting a running tunnel or refreshing groups that use it (`TunnelConfiguration.isEqualIgnoringOnDemandRules`).
- `isOnDemandEnabled` (the armed/disarmed switch, the yellow state in the tunnels list and the Map Home standby state) stays on the manager and never goes in the text. Whether a tunnel is switched on is device state, not configuration.

Editors:

- **iOS** has no text editor; the rule editor (see UI) edits the list instead. The view model is in one mode at a time (`ActivateOnDemandViewModel.setRules`): a list that is exactly a preset's expansion (`ActivateOnDemandOption(exactlyMatching:)`, which, unlike `init?(rules:)`, does not fold `Cellular` into `NonWiFi` or `ProbeURL = none` into the automatic probe) shows the switches; anything else is custom. On opening, sections in the text decide the mode. Saving in custom mode writes the list into the text; saving with the switches rewrites existing sections to match them and writes none otherwise, so the two cannot disagree. "Replace with Simple Settings" drops the sections. `TunnelViewModel` carries `onDemandRules` through, so saving the form never drops sections.
- **macOS**: while the text contains an `[OnDemand]` header, the simple controls are replaced by "Set by the [OnDemand] sections below", and the sections win on save. Deleting the sections brings the controls back. The syntax highlighter knows the section, its keys and quoting; this had to be in phase 1 because the editor disables Save while the highlighter reports an error.

Migration: custom rules can only come from the text, so a tunnel with custom system rules and no sections should not exist. Both editors still handle it: they take `configuration.onDemandRules ?? customOnDemandRules` and save them into the text.

Import: a config with `[OnDemand]` sections installs the rules disarmed. `TunnelsManager.add` already leaves `isOnDemandEnabled` false for a new manager; it needs to stay that way, so opening a file someone sent you never starts a tunnel by itself. The import confirmation should mention that the config includes on-demand rules.

## Groups

Failover and tunnel-in-tunnel groups have no config text of their own: their on-demand settings travel from the editors to `TunnelsManager.addGroup` / `modifyGroup` as an `OnDemandActivation` (`Sources/WireGuardApp/Tunnel/FailoverGroup.swift`), and the manager's `onDemandRules` are the stored result. Custom rules are also recorded in the group's provider configuration (`ProviderConfigurationKeys.groupOnDemandRules`, JSON, app-only), because the system copy reads back lossily: `ProbeURL = none` looks like the automatic probe and `Cellular` like `NonWiFi`, so a custom list could reopen as a preset and be rewritten on the next save. `TunnelContainer.customOnDemandRules` prefers that record (for tunnels, the `[OnDemand]` sections), compared with `ActivateOnDemandOption(exactlyMatching:)`; groups saved before the record existed fall back to the system copy.

`OnDemandActivation` gains `rules: [OnDemandRule]?`. It is optional, so the synthesized `Codable` decodes it with `decodeIfPresent` and omits it when nil: payloads from before the field (the `FailoverGroup` / `TunnelInTunnelGroup` models nest it) decode as simple settings, and simple-only activations encode exactly as before.

- **Custom mode**: `rules` set and not empty (`customRules`). The rules are applied as written and the simple fields are ignored. An empty list means simple mode.
- **`isEnabled`**: true when there are custom rules, otherwise either simple interface switch. Saving a group arms on-demand whenever it has rules, as groups always did; unlike tunnels, groups have never kept arming as a separate setting across edits.
- **`toActivateOnDemandOption()`** still describes only the simple fields. Nothing applies it directly any more: `TunnelsManager.applyOnDemandActivation(_:on:)` applies the custom rules through `OnDemandRule.apply`, or the preset, then arms on-demand if `isEnabled` and at least one rule survived conversion (rules for an interface the platform lacks are dropped). It mirrors `applyOnDemandRules(of:fallback:on:)` for tunnels.
- **View model**: `ActivateOnDemandViewModel.toOnDemandActivation()` copies `customRules` into `rules`, and `init(from:)` reads them back, so saving a group's other settings never drops its rules.
- **Warm spare** is not offered for groups; `supportsWarmSpare` reads the preset, which is `.off` for custom rules, so nothing changes there.
- **Import**: groups imported from a zip get an empty `OnDemandActivation()`, as before. Group exports (`[FailoverGroup]`, `[TunnelInTunnelGroup]`) carry no on-demand settings, preset or custom; adding `[OnDemand]` sections to them would be a natural follow-up using the helper below.

Editors:

- **iOS** (`FailoverGroupEditTableViewController`, `TunnelInTunnelEditTableViewController`, shared rows in `GroupEditShared.swift`): the same layout as the tunnel editor. Simple mode shows the switches, the SSID row and "Advanced Rules…"; custom mode shows "Advanced Rules…" (with the rule count) and "Replace with Simple Settings". "Advanced Rules…" pushes the phase 2 `OnDemandRuleListEditTableViewController` (`showGroupOnDemandRuleEditor`), seeded with `editableRules`, and each change goes through `setRules`.
- **macOS** (`FailoverGroupEditViewController`, `TunnelInTunnelEditViewController`, `GroupOnDemandRulesEditor`): an "Advanced On-Demand Rules" text area under the simple controls, in which the user writes `[OnDemand]` sections in the same syntax as a tunnel config. It reuses `ConfTextView`, so highlighting, quoting and the Save gate on highlighter errors work as in the tunnel editor. While the text contains an `[OnDemand]` header the simple controls give way to "Set by the [OnDemand] sections below" (`OnDemandControlsRow.isOverriddenByConfigText`); empty text means the simple controls apply. On save the text goes through `OnDemandRule.rules(fromWgQuickSections:)`, a small reader for text made only of `[OnDemand]` sections that reuses the section parser (`init(wgQuickAttributes:)`, quote-aware comment stripping, list-key joining); `wgQuickSections(_:)` writes the current rules back into the editor. Errors use the existing `ParseError.localizedMessage`, plus messages for a stray line or a non-`[OnDemand]` section. A text editor was chosen over a macOS rule list because the tunnel editor on macOS is already text, the syntax is documented once, and the parser, highlighter and error messages already exist; a list editor can follow if the iOS one proves itself.
- **Detail views** (iOS UIKit and SwiftUI, macOS): custom group rules are summarised one line per rule, as for tunnels. The SwiftUI failover and tunnel-in-tunnel screens gained an on-demand section for this (`GroupOnDemandSection`, sharing `OnDemandSummaryRows` with the tunnel screen).

A member's own `[OnDemand]` sections have no effect while it runs inside a group: the group's manager is the one the system evaluates. Both group editors on both platforms say so, naming the members whose configs have sections (`TunnelsManager.memberNamesWithOwnOnDemandRules`), and update the note as members change.

## Interactions With Existing Features

- **Warm spare** requires "Always On" (`supportsWarmSpare`, currently `anyInterface(.anySSID)`). Re-expressed as: exactly one rule, `Connect`, `Interface = Any`, no other conditions. Anything else disables warm spare, as today.
- **Captive portal probe** stays automatic on `Connect` rules unless the rule sets its own `ProbeURL` or `ProbeURL = none`.
- **Ignore** makes "armed but idle" also cover "armed and connected, left alone". The list switch and the Map Home standby state already read the connection status, so they show the right thing.
- **Multiple on-demand tunnels (F2)** in `DESIGN-multiple-on-demand-tunnels.md`: richer rules make it harder to predict which of several armed tunnels the system will start. F2's overlap warnings would need to compare rule lists instead of presets; a conservative first version can warn whenever two armed tunnels both have custom rules.

## UI

Simple mode stays the default. The existing controls (Wi-Fi / cellular or Ethernet / SSID list) are shown whenever the rule list matches a preset expansion.

- **Detail views** (both platforms): a "Custom rules" summary when the list is not a preset, one plain-language line per rule: "Wi-Fi “Home”, “Home-5G” with DNS 192.168.50.1: disconnect".
- **iOS editor**: an "Advanced Rules…" row under On-Demand opens an ordered list (add, delete, drag to reorder) and a per-rule editor: action, interface, SSIDs (the same list-with-add-rows pattern as `SSIDOptionEditTableViewController`, including "add connected"), search domains, DNS servers, probe URL. Converting from simple mode seeds the list with the preset's expansion so nothing is lost. The domain lists for `EvaluateConnection` wait for phase 4.
- **macOS editor**: the text is already the editor. `ConfTextStorage` and the highlighter learn the section and keys. `OnDemandWiFiControls` shows "Custom rules (edit in the text)" when the list is not a preset, plus a button that writes the current preset's expansion into the text as a starting point.
- **Editor warnings**: rules that can never match because earlier rules already match every network they could; a platform-specific interface type on the wrong platform; domain keys on a rule that is not `EvaluateConnection` (the parser rejects these, and the iOS editor cannot create them).

## Testing

- `WireGuardKitTests`: parse/serialise round trips, including SSIDs with commas, `#`, quotes and edge spaces, given on one line and split across lines; every `ActivateOnDemandOption` preset → rules → `init?(rules:)` returns the same preset; malformed sections (unknown action, `ConnectDomains` on a `Connect` rule, bad IP in `DNSServer`) are rejected with a useful error.
- NetworkExtension conversion needs Xcode: manager rules → model → manager rules is identity for every preset.
- Device: home SSID + DNS server match, a same-named hotspot without that resolver, `Ignore` on a network while connected and while idle, cellular ↔ Wi-Fi transitions, and `EvaluateConnection` with a split-horizon domain.

## Phases

1. **Done.** Model, parser and serialiser, tests, NetworkExtension conversion, migration fallback, read-only summaries in detail views (iOS UIKit and SwiftUI, macOS), the macOS highlighter and custom-rules state, macOS parse-error alerts. `EvaluateConnection` is parsed and applied as well, so it can be tried on a device; no UI offers it.
2. **Done.** iOS rule editor. `OnDemandRuleListEditTableViewController(rules:onChange:)` edits an ordered list and reports every change; it does not know about tunnels, so the group editors can push it in phase 3. `OnDemandRuleEditTableViewController` edits one rule (Connect / Disconnect / Ignore; Any / Wi-Fi / Cellular, where choosing Cellular writes `NonWiFi` unless the rule already said `Cellular`, and Ethernet is offered only to a rule that already has it; SSIDs with "add connected"; search domains; DNS servers; automatic / none / custom probe), validated with the parser's own validators, invalid values in red plus an alert as in the tunnel editor. `EvaluateConnection` is never offered; such rules from the text open read-only, and can be moved or deleted. Warnings: unreachable rules (`OnDemandRule.unreachableRuleIndices`; a `Connect` rule's automatic captive-portal probe counts as a condition, since behind a portal that rule does not match), Ethernet rules on iOS, and a footer nudge when some networks match no rule (`OnDemandRule.coversEveryNetwork`, open question 1). New rules go before a final catch-all.
3. **Done.** Group `OnDemandActivation.rules`, applied ahead of the simple settings; the phase 2 rule editor behind "Advanced Rules…" in the iOS group editors; an `[OnDemand]` text area in the macOS group editors; rule summaries in all group detail views; the member-rules note. See Groups.
4. `EvaluateConnection` in the editors and docs, after device testing. The API accepts it on a tunnel provider manager, but it depends on the system resolver triggering the VPN, and there are forum reports of DNS-triggered on-demand behaving differently across apps on macOS [[Apple Developer Forums; 2023](https://developer.apple.com/forums/thread/737122)]. It should not ship until it has been seen working on both platforms.

## Open Questions

Decided: keep the `NonWiFi` alias.

1. **No rule matches.** What the system does when none of the rules match should be confirmed on device. Until then the iOS editor nudges toward ending with a rule for any network (a footer when `OnDemandRule.coversEveryNetwork` is false); every preset already covers every network.
2. **Key names.** Short names (`SSID`, `DNSServer`) or the profile's (`SSIDMatch`, `DNSServerAddressMatch`)? This is close; see the alternatives below.

## Addendum: Alternatives Considered

### Where the rules live

**Rules only on the manager, added to the text at export time.** No parser change, and the extension never sees the rules. Passed over because the macOS text editor, which is the only editor there is on macOS, could not edit rules, and import would need its own path to pull them back out. Two representations kept in step by hand is how `create(from:)` ended up reading unknown shapes as "off".

**A sidecar file** (`home.ondemand.json` next to `home.conf` in zip exports). Keeps `.conf` files clean for other clients. Passed over because single-file import, QR codes and the text editor all lose the rules, and a `.conf` and its sidecar drift apart as soon as one is renamed.

**Import of `.mobileconfig` VPN payloads.** A profile already carries `OnDemandRules`. Not a replacement: profiles are not how people write or share WireGuard configs. It is a reasonable later import path, and the profile-derived `Action` and `Interface` values make the mapping direct.

### Shape of the syntax

**Indexed keys in `[Interface]`** (`OnDemand1Action = Disconnect`, `OnDemand1SSID = Home`, …). No new section header, so the parser's section handling is untouched. Passed over because reordering rules means renumbering every key, gaps in the numbering need a meaning, and it reads badly.

**One line per rule in `[Interface]`** (`OnDemand = disconnect wifi ssid=Home dns=192.168.50.1`). Compact, and order is line order. Passed over because it needs its own tokenizer inside a value, and the SSID quoting problem gets worse: spaces, `=` and commas all become delimiters.

**Rules hidden in comments** (`#! OnDemand: …`). Every other WireGuard client ignores comments, so configs would stay portable, which nothing else here offers. Passed over because the parser discards comments and the serialiser regenerates text, so these would need special handling on both sides. Silent ignoring is also a risk: a user who expects "disconnect at home" gets a tunnel that never connects or never stops on another client, with no error. `ExcludedIPs` already chose explicit WGnext-only keys; this follows it.

**Nested `[OnDemandDomains]` sections for `EvaluateConnection`.** Represents the full `ActionParameters` array. Passed over for now because it makes section order significant across sections, and one connect-if-needed plus one never-connect list per rule covers the usual split-DNS setup. The flattened keys do not block adding it later.

### Key names

**The profile's names verbatim** (`InterfaceTypeMatch`, `SSIDMatch`, `DNSDomainMatch`, `DNSServerAddressMatch`, `URLStringProbe`). Admins who know profiles would recognise them, and the mapping would be zero-effort. Passed over, narrowly: the wg-quick dialect uses short nouns (`DNS`, `Address`, `Endpoint`); `Match` on every key except `Action` adds nothing inside a section that is made of matches; and `DNSDomainMatch` sits badly next to this dialect's `DNS` key, which also carries search domains. The values do come from the profile, so that knowledge still transfers. Open question 3.

**Separate keys per action** (`DisconnectSSID = Home`, `ConnectSSID = Office`). Reads naturally for single-condition rules. Passed over because a rule has one action and several conditions; spreading the action across keys allows contradictory rules.

### SSID encoding

**One SSID per line, no splitting** (the first version of this document). Does not work with the current parser: repeated lines are joined with `,` before splitting, and `#` and edge whitespace are lost before the key is known.

**Backslash escapes without quotes** (`SSID = Joe's\, upstairs`). Smaller change to the list splitter. Passed over because comment stripping still needs escape awareness, edge spaces still need a marker, and escapes are harder to read than quotes.

**A hex form** (`SSIDHex = 4361666520233220`), written by the serialiser only for awkward names. Survives the existing parser unchanged, since hex has no commas, `#` or spaces. Passed over as the main form because nobody can read or type it, but it is the fallback if quote-aware parsing in the `[OnDemand]` section proves fragile.

**Percent-encoding** (`Caf%C3%A9%20%232`). Same robustness as hex, still unreadable, and `%` is itself legal in SSIDs, so every name with a `%` needs escaping too.

### Scope

**More presets instead of general rules** (add "except these DNS servers", "ignore on these SSIDs", … to `ActivateOnDemandOption`). Keeps the UI simple. Passed over because each condition multiplies the presets, and the count-based reverse mapping in `create(from:)` already struggles at three rules. Presets survive as simple mode over the general model.

**Matching by BSSID in the extension** (see the earlier discussion of `NEHotspotNetwork.fetchCurrent`). Not a system rule, so it cannot stop the tunnel starting, only make it pass traffic through. Deferred: DNS server matching covers the "same SSID, different network" case for most home networks without the VPN icon staying on.
