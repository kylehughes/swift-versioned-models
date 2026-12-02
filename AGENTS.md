# AGENTS.md

Repository guidance for agents working on `swift-versioned-models` (`VersionedModels`).

## Package boundary

- **Product and library target:** `VersionedModels` (`Sources/VersionedModels/`). Pure Swift standard library with zero external dependencies and **no `Foundation` or UI framework imports**.
- **Test target:** `VersionedModelsTests` (`Tests/VersionedModelsTests/`). Uses Swift Testing (`Testing`) and `Foundation` (`JSONEncoder`/`JSONDecoder`, `PropertyListEncoder`/`PropertyListDecoder`). Public-contract tests import `VersionedModels` normally without `@testable`.
- **Compile-failure fixtures:** `Tests/CompileFailures/`, verified across Swift 5 and Swift 6 modes by `Scripts/check-compile-failures.py`.
- **Documentation catalog:** `Documentation/VersionedModels.docc/`.
- **Two-layer design:**
  1. Format-agnostic core (`ModelVersion`, `Versionable`, `MigrationChainValidationScope`, `VersionMigrationError`). Must never require `Codable`.
  2. Additive `Codable` persistence (`DecodableVersionable`, `CodableVersionable`, `VersionedModelDecoder`, `VersionedPayload`, `VersionedEnvelope`, `FlattenedVersionedPayload`, `UnkeyedVersionedPayload`, `VersionedPayloadFormat`, `KeyedVersionedPayloadFormat`, `FlattenedVersionedPayloadFormat`, `VersionedPayloadFormats`, `VersionedPayloadDecodingError`, and `Keyed*Container` helpers).

## Invariants to preserve

1. **Wire compatibility:** The default `VersionedEnvelope` (`VersionedPayload<Model, VersionedPayloadFormats.Envelope>`) encodes and decodes a keyed container with exact lowercase ASCII keys `"version"` (`Model.version.rawValue` as `UInt`) and `"model"` (the concrete model encoded directly with no wrapper). `encode(to:)` remains explicit because `version` is computed, and `VersionedEnvelope<Model>.CodingKeys` remains accessible via the constrained `CodingKeys` typealias.
2. **Decoding validation order:** Always read the raw `UInt` version first and validate via `DecodableVersionable.validateVersion(rawValue:)`: reject `rawValue > Model.version.rawValue` with `VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination`, then resolve `Model.Version(rawValue:)` and reject `nil` with `VersionedPayloadDecodingError.versionUnknown`, before touching the model payload. Re-encoding must stamp `Model.version`.
3. **Initializer naming:** `Versionable` uses `init(migratingFrom previous: Previous) throws` rather than `init(from:)` so types with custom `Decodable.init(from:)` or `RawRepresentable` conformances do not hit associated-type inference ambiguity on `Previous`.
4. **Type-safe single-pass chain dispatch, sealing, and termination:** Keep `associatedtype Previous = Never` unconstrained on `Versionable`. Keep the three underscored witness hooks (`_previous`, `_migrate(from:to:)`, and non-generic `_decode(version:from:to:)`) implemented in the two mutually exclusive constrained extensions (`Previous == Never` and `Previous: Versionable`/`DecodableVersionable, Previous.Version == Version`), backed by `@available(*, unavailable, message:) @inlinable` unconstrained fallbacks with fail-safe root bodies (no `fatalError()`). Public entry points (`migrate`, `canMigrate`, `reachableVersions`, `validateMigrationChain`, `decode(rawVersion:...)`) are single-implementation `@inlinable` extension methods. Always check `Previous.version.rawValue < version.rawValue` before recursing so misconfigured chains throw `VersionMigrationError.invalidMigrationChain` instead of recursing infinitely, even if a `ModelVersion` conformer overrides `Comparable.<`. Keep `decode` and `migrate` lazy over walked links, while `reachableVersions` and `validateMigrationChain` inspect every link down to the root.
5. **Compiler and style policy:** Swift 6.4 tools (`swift-tools-version: 6.4`), Swift 6 language mode, `.treatAllWarnings(as: .error)` on all Swift targets, `@inlinable` on public generic APIs, and strict `.swift-format` compliance.

## Verification commands

Run from the repository root (requires Swift 6.4 / Xcode 27.2 and Python 3):

```sh
swift build
python3 Scripts/check-tests.py
python3 Scripts/check-tests.py --configuration release
python3 Scripts/check-compile-failures.py
swift format lint --strict --recursive Package.swift Sources Tests
```

Build and verify static DocC output (use a fresh non-existent output path):

```sh
mkdir -p .build
DOCS_PREVIEW_DIR=$(mktemp -d .build/docs-preview.XXXXXX)
python3 Scripts/docs.py --output "$DOCS_PREVIEW_DIR/site"
```

Run Swift Testing on the iOS Simulator (requires an installed iOS 27.2 Simulator runtime):

```sh
python3 Scripts/Simulator/simulator.py \
  --runtime com.apple.CoreSimulator.SimRuntime.iOS-27-2 \
  --floor 16.0 \
  --device-type com.apple.CoreSimulator.SimDeviceType.iPhone-17
```

See [README.md](README.md) for consumer usage, wire contract details, and CI/release workflow summaries.
