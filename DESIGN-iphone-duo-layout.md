# iPhone Duo Layout Support (iOS)

Plan for making the iOS app behave well on iPhone Duo: a compact outer display,
a large inner display, and partially folded poses in between. The existing UI
stays. Apple's guidance is to let an adaptive layout expand into the available
space, and the app's container structure (`UITabBarController` →
`UISplitViewController` → `UINavigationController`s hosting SwiftUI and UIKit
screens) is the structure the system adapts for us. The work is a set of
targeted fixes where the app makes its own navigation or chrome decisions.

## References

- Preparing your app for iPhone Duo (Apple developer documentation, 2026):
  https://developer.apple.com/documentation/technologyoverviews/preparing-your-app-for-iphone-duo
- Designing for iPhone Duo (HIG, 2026):
  https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo
- TN3187, Migrating to the UIKit scene-based life cycle:
  https://developer.apple.com/documentation/technotes/tn3187-migrating-to-the-uikit-scene-based-life-cycle
- Apple Developer Forums threads 848047 (size classes, no device checks) and
  847854 (reserved regions are the API for manual fold layout).

## What the platform does for us

- **Size classes.** The outer display is compact width; the inner display is
  regular width. A split view collapses to one column on the outer display and
  expands on the inner display, exactly as it does between compact and regular
  environments today. Folding and unfolding is therefore a live
  collapse/expand transition while the app is running, often with a detail
  screen on screen.
- **Fold-aware containers.** Standard split views adjust column widths and
  margins to the fold.
- **Vertical bars.** On the outer display, and on the inner display in
  landscape, tab bars and toolbars move to a vertical strip at the side. This
  only applies to bars that navigation containers own (`navigationItem`,
  `toolbarItems`, SwiftUI `.toolbar`). Custom bars drawn in content do not
  move.
- **Full-bleed only with the new SDK.** Apps built with Xcode 26 or earlier do
  not extend under the status bar and camera on iPhone Duo.

## Audit of the current app

| Area | Current state | Duo impact |
| --- | --- | --- |
| Device checks | No `userInterfaceIdiom` or orientation checks drive layout | Nothing to do |
| Orientations | iPhone supports portrait + both landscapes | Matches Apple's "support all orientations" |
| Window | `AppDelegate` builds `UIWindow(frame: UIScreen.main.bounds)` | Needs scenes (see step 3) |
| Split view | Classic API: `viewControllers = [masterNC, detailNC]`, `preferredDisplayMode = .allVisible`, `collapseSecondary` delegate only | Detail stack is not moved back to the detail column when the device unfolds |
| Routing | `AppRouter.push()` / `dismissDetail()` choose a column by reading `isCollapsed` at tap time | Same root cause: the choice goes stale after a fold |
| Home header | `TunnelsHomeView.header` draws globe and + buttons in an `HStack`; host hides the nav bar | Buttons stay a horizontal row when the system wants side bars |
| Settings | `SettingsView` host hides the nav bar and draws its own title | Same as Home |
| Add Tunnel sheet | Draws its own grabber | Use the system sheet grabber and placement |
| Map Home | `ConnectionMapView` sizes from its bounds; card and camera insets are fixed (44 pt sides) | Scales fine; card and arcs can land on the crease when half-folded |
| SwiftUI fixed frames | Icon and glyph sizes only | Nothing to do |
| UIKit editors / detail tables | Standard navigation controllers and table views | Expected to adapt unchanged |

`TunnelsListTableViewController` under `UI/iOS/ViewController/` still has
classic split-view code but is no longer instantiated on iOS (the SwiftUI Home
replaced it). It is out of scope here.

## Plan

### Step 1: Column-style split view and router cleanup (implemented)

The highest-risk item, and worth doing for any iPhone that rotates between
compact and regular widths (Plus/Max in landscape).

- `MainViewController` uses `UISplitViewController(style: .doubleColumn)` and
  installs its stacks with `setViewController(_:for: .primary/.secondary)`.
- `.allVisible` (deprecated) becomes `preferredDisplayMode =
  .oneBesideSecondary` with `preferredSplitBehavior = .tile`, which keeps the
  Settings-app look on wide displays. The display-mode toggle button stays
  hidden, as it is today.
- The empty detail placeholder becomes its own `EmptyDetailViewController`
  class instead of a bare `UIViewController` compared by type.
- Delegate: `splitViewController(_:topColumnForCollapsingToProposedTopColumn:)`
  returns `.primary` when the detail column holds the placeholder and
  `.secondary` otherwise, replacing `collapseSecondary` (which only applies to
  classic split views). `displayModeForExpandingToProposedDisplayMode` returns
  `.oneBesideSecondary`.
- `AppRouter.push()` always installs the detail through
  `setViewController(_:for: .secondary)` followed by `show(.secondary)`. It no
  longer pushes onto the primary stack when collapsed, so UIKit owns which
  column a detail lives in across fold/unfold. `dismissDetail()` restores the
  placeholder and shows `.primary`.

Verification (Xcode 27 simulator, iPhone Duo):

1. Inner display: open a tunnel, fold to the outer display. The tunnel detail
   is on top with a back button to Home.
2. Outer display: open a failover group, push Connection Details, unfold. The
   group is in the detail column with Connection Details still pushed; Home is
   in the primary column.
3. Delete or rename the tunnel being shown, in both states.
4. Open a tunnel from a Home Screen quick action on each display.
5. Repeat 1–2 on a non-Duo iPhone Pro Max by rotating.

### Step 2: System bars instead of custom headers (implemented)

- Home: the globe and + buttons are `navigationItem.rightBarButtonItems` on
  `TunnelsHomeHostingController`, and the "Tunnels" header is the navigation
  bar's large title. The navigation bar is no longer hidden. The buttons take
  the theme accent through the window tint, as before.
- Settings: the title is the Settings navigation controller's large title;
  `SettingsView` no longer draws one.
- Add Tunnel sheet: the hand-drawn grabber is gone; the sheet uses
  `sheetPresentationController.prefersGrabberVisible`.
- `ThemedHostingController.hidesNavigationBar` is removed. Nothing hides the
  navigation bar any more.
- Screens pushed onto these stacks set `largeTitleDisplayMode = .never`, so
  only the two roots use large titles. This matters when collapsed: the detail
  stack sits inside the primary navigation controller, which now prefers
  large titles.
- Bar default appearances are used (transparent at the scroll edge, material
  once content scrolls under), which lets the SwiftUI screen background show
  through and keeps Liquid Glass bars intact.

The visual design of the cards and lists does not change.

Verification:

1. Home and Settings show a large title that collapses into the bar on
   scroll, with content passing under the bar (not over it). If UIKit does
   not pick up the SwiftUI scroll view, the title will not collapse; fall
   back to `setContentScrollView(_:)` or SwiftUI `.navigationTitle`.
2. On the iPhone Duo outer display and the inner display in landscape, the
   globe and + buttons appear in the vertical side bar.
3. Accent changes in Settings recolor the bar buttons live.
4. Opening a tunnel when collapsed shows a standard (small) title.
5. The Add Tunnel sheet shows one grabber and no gap above the title.

### Step 3: UIScene life cycle (implemented)

Required independently of Duo: building with the iOS 27 SDK (needed for
full-bleed on Duo) makes the scene-based life cycle mandatory (TN3187). TestFlight
build 1425, archived with Xcode 27.2, crashed at launch on iOS 27.2.1 in
`_UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption` for exactly this
reason. Single scene only; multiple windows are not a goal.

- `Info.plist` has a `UIApplicationSceneManifest` (one window scene,
  `$(PRODUCT_MODULE_NAME).SceneDelegate`, multiple scenes off).
  `AppDelegate.application(_:configurationForConnecting:options:)` returns the
  same configuration with `delegateClass` set, so the scene delegate is found
  even if the class name in the plist fails to resolve.
- `SceneDelegate` (`UI/iOS/SceneDelegate.swift`) creates the window and
  `RootTabBarController` in `scene(_:willConnectTo:options:)` and owns:
  file opens (`scene(_:openURLContexts:)`, `connectionOptions.urlContexts` at
  cold launch), quick actions (`windowScene(_:performActionFor:)`,
  `connectionOptions.shortcutItem` at cold launch), status refresh
  (`sceneDidBecomeActive`) and quick-action rebuilding
  (`sceneWillResignActive`).
- `AppDelegate` keeps logging, Spotlight indexing and the
  `UNUserNotificationCenterDelegate`. A captive-portal notification tap goes
  to the connected `SceneDelegate`; if none has connected yet it is held and
  delivered from `sceneDidConnect(_:)`.
- State restoration: the app-level hooks are gone. `SceneDelegate`
  returns an `NSUserActivity` (`<bundle id>.restoration`, declared in
  `NSUserActivityTypes`) naming the tunnel or group whose detail is showing
  (`MainViewController.displayedDetailTunnelName`, read from
  `ThemedHostingController.tunnelName`), and reopens it at the next launch
  unless the launch was for a file or quick action.
- `MainViewController.onTunnelsManagerReady` (a single closure) became a queue,
  so a cold launch that both restores a detail and opens a file or quick action
  no longer drops all but the last.
- `@UIApplicationMain` became `@main`.

Spotlight only indexes an "open the app" item and there is no widget deep link
or URL scheme, so there is no `scene(_:continue:)` handling to add.

Verification: archive with Xcode 27.2, install the Release build, and launch
from the Home Screen without the debugger (Xcode-attached runs may only log the
runtime issue). Then: cold launch; `.conf` / `.zip` open from Files and the
share sheet, both cold and while running; a Home Screen quick action, cold and
while running; captive-portal notification tap, cold and while running; kill
the app on a tunnel detail and relaunch (detail reopens).

### Step 4: Map Home and the fold (implemented)

- `MapHomeViewController`'s root view is a `FoldTrackingView`
  (`MapHome/FoldTrackingView.swift`). It reads
  `reservedRegions(kind: .division)` in `updateConstraints()` (iOS 27.1+), which
  is where UIKit tracks the read and re-runs the pass when the fold appears,
  moves or goes away, and reports the active fold rect (nil otherwise).
- Two layout guides split the screen: `mapPaneGuide` (status header and map
  camera) and `controlPaneGuide` (the card). Without a fold both cover the whole
  view, so the layout is unchanged.
  - Laptop pose (fold wider than tall): map pane above the fold, control pane
    below; the card stays below the fold when it fits (`.defaultHigh`).
  - Book pose (fold taller than wide): map pane on the leading side, card on the
    trailing side, mirrored for right-to-left layouts.
- The card hugs the safe area (`.defaultHigh`) but is held inside the control
  pane by required inequalities. The status header centers on the map pane; the
  "unlocated" chip centers on the card.
- Camera insets come from the map pane's frame instead of fixed 44 pt sides;
  the card only counts against the bottom inset when it shares the map pane.
- The map itself still draws edge to edge, under the fold.

Apple provides no layout guide for the fold; reserved regions are the API for
manual layout (forum thread 847854).

Verification (iPhone Duo simulator): open Map Home fully open (unchanged
layout), then half-fold in book and laptop poses with a single tunnel, a
failover group and a tunnel-in-tunnel selected. Arcs, markers and the status
header should stay off the crease, the card should sit wholly on one side,
and unfolding should return to the full-screen layout. Repeat in an RTL
language.

## Toolchain and CI

- The deployment target stays iOS 15. Every Duo-specific API is gated with
  `if #available` (reserved regions need iOS 27.1).
- Building needs Xcode 27 (the iOS 27 SDK declares the reserved-region API).
  `.github/workflows/build.yml` builds on the `xcode-27` runner image.
- `scripts/linux-swift/typecheck.sh` only parses UIKit files, so each step
  needs a CI build and a simulator pass.

## Out of scope

- Widgets and the Network Extension (no UI layout to adapt).
- Multiple windows / scenes.
- macOS.
- Arrangement views (`UIArrangementViewController`). Apple advises against
  putting them inside a split view, and the app's split view already covers
  the two-pane case.
