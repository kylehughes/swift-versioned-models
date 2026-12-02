# VersionedModels

[![Provenance: Software Factory](https://img.shields.io/badge/Provenance-Software_Factory-007AFF)](#provenance)
[![Platform Versions](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fkylehughes%2Fswift-versioned-models%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/kylehughes/swift-versioned-models)
[![Swift Versions](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fkylehughes%2Fswift-versioned-models%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/kylehughes/swift-versioned-models)
[![Test](https://github.com/kylehughes/swift-versioned-models/actions/workflows/ci.yml/badge.svg)](https://github.com/kylehughes/swift-versioned-models/actions/workflows/ci.yml)

`VersionedModels` migrates Swift models across schema revisions in memory and decodes older persisted `Codable` payloads forward to your current model type.

When a saved document format changes across releases, hand-written version switches and fallback decoders drift easily and often misreport files from newer app versions as corrupt data. `VersionedModels` links each model type to its immediate predecessor at compile time, runs intermediate migrations in ascending order, and validates the stored version number before reading the model payload—using the default `"version"` / `"model"` envelope, built-in flattened or unkeyed shapes, or your own custom `Codable` wire format.

If your format only adds optional properties with defaults, standard synthesized `Codable` is usually enough without an extra dependency. `VersionedModels` fits when schema changes rename fields, restructure types, run throwing upgrade logic, or need distinct errors for future and unknown versions.

## Quick start

Suppose a notes app has shipped three schema versions (`NoteV1`, `NoteV2`, and `NoteV3`) and needs to open a JSON file written by `v1`, migrate it forward to `NoteV3`, and save it back at `v3`.

```swift
import Foundation
import VersionedModels

enum NoteVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
}

enum NoteMigrationError: Error {
    case emptyBody
}

// Earliest version: Previous defaults to Never, so no migration initializer is needed.
struct NoteV1: Codable, Equatable, Sendable {
    let text: String
}

extension NoteV1: DecodableVersionable {
    static let version: NoteVersion = .v1
}

// Conforming in an extension keeps the synthesized memberwise initializer
// and lets Swift infer Previous == NoteV1 from init(migratingFrom:).
struct NoteV2: Codable, Equatable, Sendable {
    let title: String
    let body: String
}

extension NoteV2: DecodableVersionable {
    static let version: NoteVersion = .v2

    init(migratingFrom previous: NoteV1) {
        title = "Untitled"
        body = previous.text
    }
}

struct NoteV3: Codable, Equatable, Sendable {
    let title: String
    let body: String
    let tags: [String]
}

extension NoteV3: DecodableVersionable {
    static let version: NoteVersion = .v3

    init(migratingFrom previous: NoteV2) throws {
        guard !previous.body.isEmpty else {
            throw NoteMigrationError.emptyBody
        }

        title = previous.title
        body = previous.body
        tags = []
    }
}

// Load a v1 file written by an older release and migrate automatically to NoteV3.
let savedV1Data = Data(#"{"version":1,"model":{"text":"Buy groceries"}}"#.utf8)
let envelope = try JSONDecoder().decode(VersionedEnvelope<NoteV3>.self, from: savedV1Data)

let currentNote: NoteV3 = envelope.model // title: "Untitled", body: "Buy groceries", tags: []
let currentVersion: NoteVersion = envelope.version // .v3

// Re-encoding writes version 3 with the NoteV3 payload directly under "model".
let upgradedData = try JSONEncoder().encode(envelope)

// Wrap a newly created model with VersionedEnvelope(_:) to persist it at its current version.
let newData = try JSONEncoder().encode(VersionedEnvelope(NoteV3(title: "Plan", body: "Ship v3", tags: ["release"])))
```

Without `VersionedModels`, you would maintain a separate wrapper enum, decode `"version"` manually, switch over every historical case to decode `"model"`, and chain the upgrade steps yourself while keeping future-version checks ahead of payload decoding. Both approaches still require defining each historical model type and its upgrade step; `VersionedModels` owns the wire format dispatch, version validation, and single-pass step-by-step migration.

> [!NOTE]
> Use `CodableVersionable` on types that do not already declare `Codable`. Declare `DecodableVersionable` directly on types that already conform to `Codable`—applying `CodableVersionable` to an already-`Codable` type is a compile error in Swift because `Encodable` conformance cannot be re-declared. Historical versions that you no longer write only need `Decodable` and `DecodableVersionable`.
>
> `init(migratingFrom:)` must be synchronous and spelled exactly `init(migratingFrom:)`. Because `Previous` defaults to `Never`, an `async` or mislabelled initializer silently turns a model into a second root; call `validateMigrationChain()` in tests (or declare `typealias Previous = NoteV1` explicitly) to catch disconnected links immediately.

## Installation

Add `swift-versioned-models` to your `Package.swift` dependencies and add the `VersionedModels` product to your target:

```swift
dependencies: [
    .package(url: "https://github.com/kylehughes/swift-versioned-models.git", from: "1.0.0"),
],
targets: [
    .target(
        name: "YourTarget",
        dependencies: [
            .product(name: "VersionedModels", package: "swift-versioned-models"),
        ]
    ),
]
```

In Xcode, open **File > Add Package Dependencies...**, enter `https://github.com/kylehughes/swift-versioned-models.git`, choose a version rule starting at `1.0.0`, and link the `VersionedModels` library product to your target.

## Usage

`VersionedModels` is split into two layers so you can use versioned migration chains without taking on `Codable`.

### Format-agnostic migration in memory

`Versionable` requires only a `ModelVersion` enum and a predecessor chain—no `Codable` conformance. Use it for in-memory types that hold closures, handles, or other non-`Codable` state, or as a base for custom serialization formats.

```swift
import VersionedModels

enum ActionVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

struct ActionV1: Versionable {
    static let version: ActionVersion = .v1
    let run: () -> Int
}

struct ActionV2 {
    let run: () -> String
}

extension ActionV2: Versionable {
    static let version: ActionVersion = .v2

    init(migratingFrom previous: ActionV1) {
        let oldRun = previous.run
        run = {
            "value=\(oldRun())"
        }
    }
}

let actionV1 = ActionV1(run: { 42 })
let migrated = try ActionV2.migrate(from: actionV1)
let fluent: ActionV2 = try actionV1.migrated()
let output = migrated.run() // "value=42"
```

- `Model.migrate(from:)` and `instance.migrated(to:)` return the input unchanged when it is already an instance of `Model` without calling `init(migratingFrom:)`.
- `Model.canMigrate(from:)`, `instance.canMigrate(to:)`, and `Model.canMigrate(fromVersion:)` are non-throwing predicates that walk ascending links without running migration initializers.
- `ModelVersion.earliest` and `ModelVersion.latest` return the smallest and largest declared cases by `rawValue` across `allCases` (or `nil` if `allCases` is empty).
- Linking a predecessor that does not conform to `Versionable` in the same `ModelVersion` family, or linking a `DecodableVersionable` type to a non-`DecodableVersionable` predecessor, fails at compile time with a tailored diagnostic.

#### Type and concurrency constraints

- **Classes:** Class conformers must be `final` (and declare `convenience init(migratingFrom:)` when conforming in an extension).
- **Generic models:** Declare a computed `static var version` rather than `static let` (Swift forbids stored static properties on generic types).
- **Public libraries:** Making a `Versionable` model `public` requires every predecessor in its chain to be `public` as well.
- **MainActor default isolation:** In targets built with `-default-isolation MainActor`, declare persisted models `nonisolated struct` if you decode or migrate them off the main actor.
- **Existential key paths (Swift 6.4.2):** Prefer `items.map { $0.modelVersion }` over `items.map(\.modelVersion)` on `[any Versionable<V>]` to avoid a Swift 6.4.2 compiler crash.

### Built-in and custom payload formats

`VersionedPayload<Model, Format>` pairs a versioned model with a `VersionedPayloadFormat` type. It relies solely on `Encoder` and `Decoder`, so it works with `JSONEncoder`/`JSONDecoder`, `PropertyListEncoder`/`PropertyListDecoder` (XML and binary), and custom `Codable` coders.

Three wire shapes ship in `VersionedPayloadFormats`:

| Typealias | Format | JSON shape |
| --- | --- | --- |
| `VersionedEnvelope<Model>` *(default)* | `VersionedPayloadFormats.Envelope` | `{"version": 1, "model": {...}}` |
| `FlattenedVersionedPayload<Model>` | `VersionedPayloadFormats.Flattened` | `{"version": 1, "text": "..."}` |
| `UnkeyedVersionedPayload<Model>` | `VersionedPayloadFormats.Unkeyed` | `[1, {"text": "..."}]` |

On the wire, the default `VersionedEnvelope<Model>` uses exact lowercase ASCII keys `"version"` (`Model.version.rawValue` as `UInt`) and `"model"` (the concrete model encoded directly with no intermediate wrapper), so the keys remain unchanged under `.useDefaultKeys`, `.convertToSnakeCase`, and `.convertFromSnakeCase`.

Decoding executes in strict order across all formats:

1. Read the raw `UInt` version number from wherever the format stores it.
2. Reject `rawValue > Model.version.rawValue` with `VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source:destination:)` before touching the model payload.
3. Resolve `Model.Version(rawValue:)` and reject `nil` with `VersionedPayloadDecodingError.versionUnknown(_:)` before touching the model payload.
4. If the resolved version equals `Model.version`, decode `Model` directly without invoking `init(migratingFrom:)`. Otherwise walk down the chain to decode the historical type at that version and run each `init(migratingFrom:)` in ascending order.
5. Report `Model.version` from `payload.version` so re-encoding upgrades the stored representation.

> [!IMPORTANT]
> Flattened formats (`FlattenedVersionedPayload` and `FlattenedVersionedPayloadFormat`) require every model in the migration chain to encode and decode using a keyed container. Decoding a single-value or unkeyed model throws `DecodingError.typeMismatch`; encoding one is unsupported and traps inside Foundation encoders. Avoid naming a model property the same as `versionKey`—encoding writes the model first and then stamps `versionKey`, overwriting any colliding key—and note that dynamic dictionary models (`[String: Value]`) will see `versionKey` as an entry during decode.

#### Customizing key names

To keep a keyed or flattened layout with your own key names, conform an uninhabited `enum` to `KeyedVersionedPayloadFormat` or `FlattenedVersionedPayloadFormat` (`versionKey` and `modelKey` must be distinct; supply camelCase names such as `"schemaVersion"` when pairing with `.convertToSnakeCase` / `.convertFromSnakeCase`):

```swift
enum SchemaEnvelopeFormat: KeyedVersionedPayloadFormat {
    static let versionKey = "schemaVersion"
    static let modelKey = "payload"
}

let decoded = try JSONDecoder().decode(VersionedPayload<NoteV3, SchemaEnvelopeFormat>.self, from: data)
let encoded = try JSONEncoder().encode(VersionedPayload(decoded.model, format: SchemaEnvelopeFormat.self))
```

#### Defining a fully custom wire shape

Conform to `VersionedPayloadFormat` for arbitrary layouts such as nested metadata objects, string version tags (`"v1"`), or encoded blobs. Parse the raw version number, then delegate to the `DecodableVersionable.decode(rawVersion:...)` overload for your payload source (keyed container, `Decoder`, `UnkeyedDecodingContainer`, or `VersionedModelDecoder`):

```swift
enum TaggedNoteFormat: VersionedPayloadFormat {
    enum CodingKeys: String, CodingKey {
        case schema
        case note
    }

    static func decode<Model>(_ type: Model.Type, from decoder: any Decoder) throws -> Model
    where Model: DecodableVersionable {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let tag = try container.decode(String.self, forKey: .schema)

        guard tag.hasPrefix("v"), let rawVersion = UInt(tag.dropFirst()) else {
            throw DecodingError.dataCorruptedError(forKey: .schema, in: container, debugDescription: "Invalid version tag")
        }

        return try Model.decode(rawVersion: rawVersion, from: container, forKey: .note)
    }

    static func encode<Model>(_ model: Model, to encoder: any Encoder) throws
    where Model: Encodable & Versionable {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("v\(Model.version.rawValue)", forKey: .schema)
        try container.encode(model, forKey: .note)
    }
}
```

When a custom format stores the encoded model inside a non-`Decoder` representation (such as a Base64 blob or nested JSON string), call `Model.validateVersion(rawValue:)` up front to reject future or unknown versions before decoding the blob, then pass a `VersionedModelDecoder` to `Model.decode(rawVersion:using:)` (either by value or `inout` if you need mutated decoder state back).

#### Nested properties in custom `Codable` types

Stored `VersionedPayload` properties (such as `var note: VersionedEnvelope<NoteV3>`) expose a mutable `model` property and work with synthesized `Codable`. When an outer versioned model embeds an independently versioned child, type historical outer models against the current inner type (or typealias) so older outer files containing newer inner payloads still decode.

Inside custom `init(from:)` and `encode(to:)` implementations, `KeyedDecodingContainer` and `KeyedEncodingContainer` provide `decodeVersioned`, `decodeVersionedIfPresent`, `encodeVersioned`, and `encodeVersionedIfPresent`, defaulting to `VersionedPayloadFormats.Envelope`:

```swift
// In init(from:)
let primary: NoteV3 = try container.decodeVersioned(forKey: .primary)
let draft: NoteV3? = try container.decodeVersionedIfPresent(
    format: VersionedPayloadFormats.Flattened.self,
    forKey: .draft
)

// In encode(to:)
try container.encodeVersioned(primary, forKey: .primary)
try container.encodeVersionedIfPresent(draft, format: VersionedPayloadFormats.Flattened.self, forKey: .draft)
```

You can also upgrade a wrapped payload without unwrapping it—preserving its format—via `payload.migrated(to: NoteV3.self)`.

### Error handling

`VersionedPayloadDecodingError` and `VersionMigrationError<Version>` conform to `Error`, `Equatable`, `Hashable`, `Sendable`, `CustomStringConvertible`, and `CustomDebugStringConvertible`. `reachableVersions()` and `validateMigrationChain(scope:)` throw `VersionMigrationError<Version>`, and `validateVersion(rawValue:)` throws `VersionedPayloadDecodingError`, so `catch` blocks receive the concrete error type without casting. Because `VersionedModels` does not import `Foundation`, `localizedDescription` uses Swift's default `Error` bridging (use `description` for logs and `String(reflecting:)` for case/value debug output), and `VersionedPayloadDecodingError` carries version numbers without a `codingPath`.

| Failure | Thrown error |
| --- | --- |
| Encoded raw version exceeds `Model.version.rawValue` | `VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source: UInt, destination: UInt)` |
| Encoded raw version is `<= Model.version.rawValue` but not a case of `Model.Version` | `VersionedPayloadDecodingError.versionUnknown(UInt)` |
| In-memory `migrate(from:)` source version exceeds destination version | `VersionMigrationError.sourceHasHigherVersionThanDestination(source: Version, destination: Version)` |
| Valid version `<= destination` is retired or unreachable in the chain | `VersionMigrationError.ineligibleForMigration(source: Version, destination: Version)` |
| Misconfigured chain link (`Previous.version.rawValue >= Self.version.rawValue`, cycle, self-loop, or duplicate version) | `VersionMigrationError.invalidMigrationChain(version: Version, previousVersion: Version)` |
| Chain validation finds declared versions missing from the chain | `VersionMigrationError.incompleteMigrationChain(destination: Version, missingVersions: [Version])` |
| Missing or wrong-type version field, or missing/corrupt model payload for a resolved version | Underlying `DecodingError`, propagated unchanged |
| Failure inside a consumer's `init(migratingFrom:) throws` | Consumer error, propagated unchanged |

Decoding and in-memory migration validate links lazily along the walked path so decoding a recent version stays `O(1)` in chain depth; call `validateMigrationChain(scope:)` or `reachableVersions()` to inspect every link down to the root.

### Validating migration chains in tests

Because Swift does not require a central `switch` over every `ModelVersion` case, call `validateMigrationChain(scope:)` on your latest model in a unit test:

```swift
import Testing
import VersionedModels

@Test func noteMigrationChainCoversAllVersions() throws {
    try NoteV3.validateMigrationChain()
}
```

Pass a `MigrationChainValidationScope` to `validateMigrationChain(scope:)` to choose which declared versions must be reachable:

- `.allVersions` *(default)*: requires every case in `Version.allCases` to be reachable along strictly ascending links.
- `.upToCurrentVersion`: validates an intermediate model type whose chain covers versions up to its own version.
- `.from(Version)`: validates chains that intentionally retired versions below a cutoff (for example, `.from(.v2)`).
- `.range(from: Version, through: Version)`: validates an intermediate chain bounded by both a retired floor and a ceiling.
- `.excluding(Set<Version>)`: validates chains that intentionally skipped or retired specific versions.

Call `reachableVersions()` to inspect the ordered list of reachable versions directly.

## Compatibility and requirements

- **Swift toolchain:** Swift 6.4 (`swift-tools-version: 6.4`), Swift 6 language mode with strict concurrency and warnings treated as errors on package targets.
- **Dependencies:** Zero external dependencies. The `VersionedModels` library target imports only the Swift standard library (no `Foundation` or UI framework imports).
- **Declared Apple platforms:** iOS 16.0+, macOS 13.0+, tvOS 16.0+, visionOS 1.0+, and watchOS 9.0+.
- **Observed test environments:** Automated checks run on macOS and iOS Simulator. Because `VersionedModels` depends only on the Swift standard library, it carries no Apple-only runtime requirements, though Linux and physical-device test runs are not part of the repository's CI workflow.

## Documentation and maintenance

API reference documentation is published at [VersionedModels documentation](https://kylehughes.github.io/swift-versioned-models/documentation/versionedmodels/).

To build, test, lint, and verify compile-time guarantees locally from the repository root:

```sh
swift build
python3 Scripts/check-tests.py
python3 Scripts/check-tests.py --configuration release
python3 Scripts/check-compile-failures.py
swift format lint --strict --recursive Package.swift Sources Tests
```

Generate a static DocC preview under a fresh output path:

```sh
mkdir -p .build
DOCS_PREVIEW_DIR=$(mktemp -d .build/docs-preview.XXXXXX)
python3 Scripts/docs.py --output "$DOCS_PREVIEW_DIR/site"
```

Run the Swift Testing suite on an installed iOS Simulator runtime:

```sh
python3 Scripts/Simulator/simulator.py \
  --runtime com.apple.CoreSimulator.SimRuntime.iOS-27-2 \
  --floor 16.0 \
  --device-type com.apple.CoreSimulator.SimDeviceType.iPhone-17
```

Repository workflows live under `.github/workflows/`:

- `ci.yml` runs build, debug tests, strict formatting, static DocC generation, and iOS Simulator tests behind the fail-closed `Required checks` gate.
- `documentation.yml` builds static DocC under the `swift-versioned-models` subpath and deploys the artifact to GitHub Pages in a separate job.
- `release.yml` validates and archives an exact commit via `workflow_dispatch`, requiring supplied release notes unless `generated_notes` is explicitly selected, and publishes only when `publish` is explicitly enabled.

## Contributions

`VersionedModels` is not accepting source contributions at this time. Bug reports will be considered through [GitHub Issues](https://github.com/kylehughes/swift-versioned-models/issues).

## Provenance

This package was produced from a written specification using Kyle Hughes' Swift Package Factory workflow. Its migration model and default wire envelope preserve file compatibility with the `Versionable` persistence system originally developed in `CodeMonkeyApple`, redesigned for Swift 6 without wrapper-enum boilerplate.

## “Author”

[Kyle Hughes](https://kylehugh.es)

[![Bluesky](https://img.shields.io/badge/Bluesky-0285FF?logo=bluesky&logoColor=fff)](https://bsky.app/profile/kylehugh.es)<br>
[![LinkedIn](https://img.shields.io/badge/LinkedIn-0A66C2?logo=linkedin&logoColor=fff)](https://www.linkedin.com/in/kyle-hughes)<br>
[![Mastodon](https://img.shields.io/mastodon/follow/109356914477272810?domain=https%3A%2F%2Fmister.computer&style=social)](https://mister.computer/@kyle)

## License

`VersionedModels` is available under the [MIT License](LICENSE).
