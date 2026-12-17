# WGnext Pro: In-App Purchase Gating

The App Store build sells one non-consumable in-app purchase, "WGnext Pro". Everything else about the
project stays as it was: the source is GPL, and anyone who builds it gets every feature.

## What Is Gated

| Pro | Free |
|---|---|
| Failover groups (incl. background probes, hot spare) | Everything the upstream client does |
| Tunnel-in-tunnel groups | Excluded routes, on-demand rules, captive portal handling |
| Warm spare cellular failover | Connection Details, Map Home, Speed Test, session history |

Only **creating and changing** a Pro feature is gated, and only in the app. The network extension never
checks anything: it runs the configuration it is handed. A group or warm spare that already exists (set up
under TestFlight, restored from a device backup, or delivered by a configuration profile) keeps connecting,
can be switched on and off, and can be deleted. Editing a member tunnel still refreshes the groups it
belongs to.

## Three Kinds of Build

| Build | How it is recognised | Pro features |
|---|---|---|
| Dev build (Xcode, `fastlane ios device`, any clone) | `STORE_GATING` not defined | Unlocked. No StoreKit call is made, no Pro UI is shown |
| TestFlight, ad hoc, App Review | `STORE_GATING` defined, App Store sandbox | Unlocked. Settings shows "Unlocked (test build)"; the purchase still works (it is free in the sandbox) |
| App Store | `STORE_GATING` defined, production | Locked until the purchase |

`STORE_GATING` is a Swift compilation condition on the iOS app target only. `project.yml` sets
`SWIFT_ACTIVE_COMPILATION_CONDITIONS: $(inherited) $(STORE_GATING_CONDITION)`, and `fastlane ios beta` passes
`STORE_GATING_CONDITION=STORE_GATING`. Nothing else defines it, so a build is ungated unless someone asks
for gating. `fastlane ios beta gating:false` uploads an ungated build.

TestFlight and the App Store receive the same binary, so that split has to happen at run time. The sandbox
is detected from the App Store receipt's file name (`sandboxReceipt`, available synchronously at launch on
every iOS version) and confirmed with `AppTransaction.shared.environment` on iOS 16+. Either signal is
enough; the second can only add "this is a test build".

The whole decision is `ProAccessPolicy.access(gatingCompiled:isTestEnvironment:hasPurchase:forceLocked:)`,
which has no StoreKit dependency and is covered by `ProAccessPolicyTests`.

## Enforcement at Save Time

Screens ask first so they can show the upgrade sheet, but the rule itself is enforced where configurations
are written. Every save of a group or of warm spare describes itself as a `ProChange` and calls
`TunnelsManager.proLockedError(for:)` before touching the keychain or preferences:

| Save | `ProChange` | Needs Pro when locked |
|---|---|---|
| `addGroup` (failover, tunnel-in-tunnel) | `.createGroup` | Always |
| `modifyGroup` (name, members, settings, on-demand) | `.changeGroup` | Always, even an edit that changes nothing: the stored form cannot be compared reliably |
| `setFailoverSettings` (the group screen's inline controls) | `.settings(.failoverGroups, from:to:)` | Unless the settings are unchanged |
| `setWarmSpareSettings` | `.settings(.warmSpare, from:to:isOn:)` | Unless unchanged, turned off or removed |

The decision (`ProAccessPolicy.featureRequired(for:)` / `lockedFeature(for:access:)`) is pure and covered by
`ProAccessPolicyTests`. A new way of creating or changing a Pro feature must save through one of these
methods, or call `proLockedError(for:)` itself. Removal, activation, on-demand switching and the member
refresh (`forEachGroupNeedingRefresh`) never call it.

Imports go through the same check: `TunnelImporter` creates groups with `addFailoverGroup`/`addTiTGroup`,
counts the ones refused with `.proFeatureLocked`, and adds "Groups were not created because they need
WGnext Pro" to its summary. The tunnels themselves are always imported.

## Offer Codes

Comped unlocks (for example for TestFlight testers moving to the App Store build) are handed out as offer
codes for the Pro non-consumable, created in App Store Connect. The upgrade sheet has a "Redeem Code" button
under Restore Purchase on iOS 16 and later (`AppStore.presentOfferCodeRedeemSheet(in:)`); on iOS 15 a code
can be redeemed in the App Store app. Either way the purchase arrives through `Transaction.updates`, which
`ProEntitlement` already listens to, so the unlock needs no code path of its own.

## Code Map

- `Sources/WireGuardApp/Store/ProAccess.swift` — `ProFeature`, `ProAccess`, `ProAccessPolicy` (pure)
- `Sources/WireGuardApp/Store/ProEntitlement.swift` — `ProEntitlement.shared`: StoreKit 2 product load,
  purchase, restore, offer code redemption, `Transaction.updates` listener, cached purchase flag,
  `didChangeNotification`
- `Sources/WireGuardApp/UI/iOS/SwiftUI/Screens/ProUpgradeView.swift` — the upgrade sheet and
  `ProUpgradeViewController.present(from:highlighting:onContinue:)`
- `Sources/WireGuardApp/Tunnel/TunnelsManager+Pro.swift` — `proLockedError(for:)`, the save-time check
  (see above)
- `AppRouter.requirePro` — asks before opening a group editor; after a purchase, "Continue" carries on into
  the editor the user was heading for
- `FailoverGroupView.updateSettings` — asks before the inline behaviour controls on the group screen save
- `WarmSpareViewController.requirePro` — asks before turning warm spare on or changing its settings; turning
  it off is always allowed
- `TunnelImporter` — a zip import still creates the tunnels; groups refused at save time are counted and the
  summary says why
- `SettingsView` — "WGnext Pro" section, present only when gating is compiled in

The product identifier is the app's bundle identifier plus `.pro`.

StoreKit 2 is async-only, so `ProEntitlement` is the one place in the app layer that uses `Task`; it exposes
plain methods and published state, and mutates that state on the main queue.

## App Store Connect Checklist

1. Create a **non-consumable** in-app purchase with product ID `<iOS bundle id>.pro`. Turn on Family
   Sharing if wanted (the app honours it either way).
2. Attach the purchase to the first gated version and submit them together. A gated build released before
   the product is approved shows "The App Store is not reachable right now" on the upgrade sheet.
3. Put this in the App Review notes. Review runs in the sandbox, where the Pro features are unlocked:

   > WGnext Pro is a one-time purchase that unlocks failover groups, tunnel-in-tunnel and warm spare.
   > Test builds, including this review build, have those features unlocked without a purchase so beta
   > testers can use them. The purchase screen is at Settings > WGnext Pro > Pro Features and works
   > normally in the sandbox, including Restore Purchase.

## Testing the Purchase Flow

- Set `STORE_GATING_CONDITION = STORE_GATING` in `Developer.xcconfig` and regenerate the project.
- A development build runs in the sandbox, so it is unlocked. Add the launch argument
  `-ProForceLocked YES` to make it behave like an App Store install. The override only removes the
  test-build unlock; it cannot lock a real purchase.
- Purchases need the product to exist for your bundle identifier (App Store Connect sandbox, or a StoreKit
  configuration file in the scheme).

## Not Done Yet

- **macOS.** The Mac app is distributed with Developer ID, outside the Mac App Store, where StoreKit cannot
  sell anything. It is never gated (`isGatingCompiled` is false off iOS) and has no upgrade sheet.
- **Free trial.**
- The repository's own wording about licences and refunds (README, CONTRIBUTING, website).
