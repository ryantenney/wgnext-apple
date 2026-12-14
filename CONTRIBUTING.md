# Contributing

## Build Setup

1. Install prerequisites: Xcode, Go 1.19+ (`brew install go`), SwiftLint (`brew install swiftlint`), XcodeGen (`brew install xcodegen`)
2. Copy the developer config template:
   ```
   cp Sources/WireGuardApp/Config/Developer.xcconfig.template \
      Sources/WireGuardApp/Config/Developer.xcconfig
   ```
3. Edit `Developer.xcconfig` and set `DEVELOPMENT_TEAM`, `APP_ID_IOS`, `APP_ID_MACOS`
4. Generate the Xcode project: `xcodegen generate`
5. Build via Xcode or fastlane:
   ```
   fastlane ios build    # iOS
   fastlane mac build    # macOS
   ```

## Submitting Changes

- Fork the repo and create a feature branch
- Keep commits focused and well-described
- Open a pull request against `master`

## Code Style

- SwiftLint is enforced (see `.swiftlint.yml`)
- Follow existing patterns: `DispatchQueue` for concurrency, completion handlers, `wg_log()` for logging, `tr()` for localization

## Licensing

This project is a GPL-3.0-or-later fork of [wireguard-apple](https://git.zx2c4.com/wireguard-apple/) (MIT). See [SUBLICENSING](SUBLICENSING) for header rules.

- **Substantively modified upstream files** (and new files containing copied upstream code): `MIT AND GPL-3.0-or-later` SPDX header, the original WireGuard LLC line unchanged, then a `Portions Copyright` line
- **New files**: `GPL-3.0-or-later` SPDX header with contributor copyright only
- **Unmodified or trivially modified upstream files**: leave headers as-is
