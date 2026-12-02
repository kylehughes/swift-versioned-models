# Specification: `swift-versioned-models` (`VersionedModels`)

## 1. Purpose and Scope

This specification defines **`swift-versioned-models`** (Swift module **`VersionedModels`**), a standalone Swift 6 package that recreates and modernizes the `Versionable` model-migration system from `CodeMonkeyApple`. It is written as a self-contained handoff for an implementing agent that does not have access to the `CodeMonkeyApple` repository.

The package provides two clean layers:
1. **Format-agnostic versioned migration (`Versionable`)**: Type-safe, step-by-step migration chains across model versions in memory, with no `Codable` requirement on models.
2. **Additive `Codable` persistence (`DecodableVersionable` + `VersionedEnvelope`)**: A versioned wire envelope that automatically decodes and migrates older persisted payloads forward to the requested destination version.

### Normative Language

The keywords **MUST**, **MUST NOT**, **SHOULD**, **SHOULD NOT**, and **MAY** carry RFC 2119 meaning:

- **MUST / MUST NOT**: Non-negotiable requirement for compatibility, correctness, or type safety.
- **SHOULD / SHOULD NOT**: Strong recommendation; deviate only with documented justification.
- **MAY**: Optional capability or design choice left to the implementing agent.

### Non-Negotiable Outcomes

1. **Package identity**: Package name `swift-versioned-models`, library product and module name `VersionedModels`.
2. **Bidirectional file compatibility**: Payloads encoded by `CodeMonkeyApple`'s `CodableVersionableEnvelope` **MUST** decode identically in `VersionedModels`, and payloads encoded by `VersionedModels`'s envelope **MUST** decode identically in `CodeMonkeyApple`'s `CodableVersionableEnvelope`.
3. **Format-agnostic core**: `Versionable` **MUST NOT** require `Codable` or `Decodable`; `Codable` support **MUST** be layered additively so non-`Codable` models can still participate in versioned migration chains (and future serialization formats can layer cleanly alongside `Codable`).
4. **Type-safety floor**: Compile-time and runtime type safety **MUST** be at least as strong as the original implementation, and all documented defects in the original implementation (Section 4.2) **MUST** be eliminated.
5. **Modern Swift 6 API without legacy symbol constraints**: Source-level symbol compatibility with `CodeMonkeyApple` is **NOT** required. Prefer clean, idiomatic modern Swift 6 naming and ergonomics.
6. **Pure Swift 6 library**: Pure Swift standard library with zero external dependencies, strict concurrency compliance, and comprehensive Swift Testing coverage.

---

## 2. File and Wire Compatibility Contract

This section is the authoritative wire specification. Any architectural improvement **MUST** preserve every requirement in this section without exception.

### 2.1 Envelope Wire Structure

The envelope **MUST** encode and decode as a **keyed container** with exactly two keys:

| Key | Wire Type | Semantics |
| --- | --- | --- |
| `"version"` | Unsigned integer (`UInt`) | The raw integer value of the model's version. Encoded as a single unsigned integer value (equivalent to a `UInt`-backed `RawRepresentable` enum using Swift's synthesized `Codable`). |
| `"model"` | Model's own `Codable` representation | The concrete model encoded **directly** at key `"model"`, with no intermediate wrapper object or enum-case discriminator around it. |

The key strings **MUST** be exact lowercase ASCII `"model"` and `"version"`. Because both are single lowercase words, they are invariant under `JSONEncoder.KeyEncodingStrategy.useDefaultKeys` and `.convertToSnakeCase` (and matching decoder strategies).

#### Wire Examples

**Example A — Struct model (`v1` and migrated `v2`) in JSON:**

```json
{
  "version": 1,
  "model": {
    "text": "Buy groceries"
  }
}
```

After decoding into `NoteV2` and re-encoding:

```json
{
  "version": 2,
  "model": {
    "title": "Untitled",
    "body": "Buy groceries"
  }
}
```

**Example B — Enum with associated value (`TimeIntervalSelection` from `CodeMonkeyApple`) in JSON:**

```swift
// Model shape in CodeMonkeyApple:
enum TimeIntervalSelection: Codable, Equatable, Hashable, Sendable {
    case builtIn(TimeInterval)
    case custom(TimeInterval)
}
// Encoded with TimeIntervalSelectionVersion.v1 (rawValue == 1):
```

```json
{
  "version": 1,
  "model": {
    "builtIn": {
      "_0": 300
    }
  }
}
```

**Example C — Property List (XML):**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>model</key>
    <dict>
        <key>text</key>
        <string>Buy groceries</string>
    </dict>
    <key>version</key>
    <integer>1</integer>
</dict>
</plist>
```

The envelope **MUST** be coder-agnostic: it **MUST** rely solely on Swift's `Encoder`, `Decoder`, and `KeyedEncodingContainer` / `KeyedDecodingContainer`, working across `JSONEncoder`/`JSONDecoder`, `PropertyListEncoder`/`PropertyListDecoder` (XML and binary), and any custom `Codable` coder.

### 2.2 Encoding Contract

When encoding an envelope holding a value of type `Model`:

1. Encode `model` directly for key `"model"`.
2. Encode `Model.version.rawValue` (as `UInt`, or `Model.version` if its `Encodable` implementation encodes `rawValue` as a single `UInt` value) for key `"version"`.
3. Encoding `Model.version.rawValue` explicitly is **RECOMMENDED** so a consumer cannot accidentally break wire compatibility by overriding `Version.encode(to:)`.

### 2.3 Decoding and Validation Order Contract

When decoding an envelope targeting destination type `Model`, decoding **MUST** execute these steps in strict order:

1. **Open keyed container** keyed by `CodingKeys` (`"model"`, `"version"`). Unknown sibling keys in the container **MUST** be ignored (standard `KeyedDecodingContainer` behavior).
2. **Decode raw version integer first**: Decode `"version"` as `UInt` (`Model.Version.RawValue.self`), **NOT** as `Model.Version.self`.
   - If `"version"` is missing, null, negative, non-integer, or wrong type, let the decoder's `DecodingError` propagate.
   - Decoding `"version"` as `UInt` before constructing `Version` is **REQUIRED** so future or unknown version numbers produce structured envelope errors rather than opaque `DecodingError.dataCorrupted`.
3. **Reject future versions before touching `"model"`**:
   - Check `decodedVersionRawValue <= Model.version.rawValue`.
   - If `decodedVersionRawValue > Model.version.rawValue`, **MUST** throw the future-version decoding error (carrying raw `source: decodedVersionRawValue` and `destination: Model.version.rawValue`) immediately, **without** attempting to decode `"model"` or construct `Model.Version`.
   - This ensures an older app opening a file written by a newer app with an incompatible or missing `"model"` shape always reports a future-version error rather than a schema `DecodingError`.
4. **Resolve known version before touching `"model"`**:
   - Attempt `Model.Version(rawValue: decodedVersionRawValue)`.
   - If `nil` (for example, `version: 0` when the earliest case is `1`, or a gap `version: 2` when only `1` and `3` exist), **MUST** throw the unknown-version decoding error (carrying raw `decodedVersionRawValue`) immediately, **without** attempting to decode `"model"`.
5. **Decode historical payload at key `"model"`** using the concrete model type corresponding to `decodedVersion`, then **migrate sequentially** step-by-step from `decodedVersion` up to `Model.version`:
   - If `decodedVersion == Model.version`, decode `Model.self` directly from `"model"` without invoking any migration initializer.
   - If `decodedVersion < Model.version`, decode the concrete historical model for `decodedVersion` from `"model"` and run each intermediate migration step in strictly ascending order (`v1 -> v2 -> ... -> Model`).
   - If `"model"` is missing or malformed for the resolved historical type, the decoder's `DecodingError` **MUST** propagate unchanged.
   - If `decodedVersion` is a valid `Model.Version` case (`<= Model.version`) that is not reachable in `Model`'s migration chain (e.g., a retired version), **MUST** throw an ineligibility/unsupported migration error (and **MUST NOT** recurse infinitely).
   - If any migration initializer throws a consumer error, that error **MUST** propagate unchanged.
6. **Stamp destination version**: The resulting envelope's `version` property **MUST** equal `Model.version` (the migrated destination version, **NOT** the decoded source version), so re-encoding the envelope upgrades the persisted file to `Model.version`.

---

## 3. Functional Semantics and Error Taxonomy

### 3.1 Version Semantics

- Versions are consumer-defined types conforming to a `Version` protocol (`RawRepresentable` with `RawValue == UInt`, `CaseIterable`, `Codable`, `Comparable`, `Hashable`, `Identifiable`, `Sendable`).
- Ordering (`<`) **MUST** be provided by default based on `rawValue` (`lhs.rawValue < rhs.rawValue`).
- Identity (`id`) **MUST** be provided by default as `self` (`public var id: Self { self }`).
- Version raw values **MAY** start at any `UInt` (commonly `1`, also `0` or arbitrary values) and **MAY** contain gaps (e.g., `1`, `10`, `20`).
- Every link in a valid migration chain **MUST** have a strictly greater version than its immediate predecessor (`Previous.version < Self.version`).

### 3.2 Migration Semantics

- **Sequential execution**: Migrating from `v1` to `v3` **MUST** execute `v1 -> v2` and then `v2 -> v3`. Intermediate versions are never skipped.
- **No-op on current version**: Migrating or decoding a payload already at `Model.version` **MUST** return the model directly without calling `init(from:)`.
- **Throwing and non-throwing steps**: The migration initializer requirement uses untyped `throws` so consumers can write either throwing (`init(from previous:) throws`) or non-throwing (`init(from previous:)`) migrations seamlessly, and throw arbitrary domain errors.
- **In-memory migration**: In addition to `Codable` envelope decoding, consumers **SHOULD** be able to migrate an already-instantiated earlier model in memory to a newer model in the same version family (e.g., `try ModelV3.migrate(from: modelV1)`).
- **Envelope immutability & value semantics**: The envelope **SHOULD** expose `public let model: Model` and `public var version: Model.Version` (always `Model.version`), initialize with `public init(_ model: Model)`, and conditionally conform to `Equatable`, `Hashable`, `Sendable`, `Encodable`, and `Decodable`.

### 3.3 Error Taxonomy

All error types **MUST** conform to `Error`, `Equatable`, `Hashable`, and `Sendable` (and **SHOULD** provide clear `CustomStringConvertible` descriptions for diagnostics).

#### Envelope Decoding Errors

Parameterizing raw values as `UInt` (not `Version`) is **REQUIRED** because the incoming file's version number may not correspond to any case in this binary's `Version` enum.

| Condition | Required Error Case | Payload |
| --- | --- | --- |
| `decodedVersionRawValue > Model.version.rawValue` | `sourceHasHigherVersionThanDestination` | `(source: UInt, destination: UInt)` |
| `decodedVersionRawValue <= Model.version.rawValue` and `Model.Version(rawValue:)` is `nil` | `versionUnknown` | `UInt` |

Providing a convenience static factory `sourceHasHigherVersionThanDestination<V: Version>(source: V, destination: V)` is **RECOMMENDED** for parity with the original API.

#### Migration Errors

Parameterized on the model's `Version` type (or `Wrapper.Version` if a wrapper design is kept):

| Condition | Required Error Case | Payload |
| --- | --- | --- |
| Source version is greater than destination version (`source > destination`) | `sourceHasHigherVersionThanDestination` | `(source: Version, destination: Version)` |
| Source version is `<= destination` but unreachable in the migration chain (e.g., retired version) or explicitly rejected by a consumer migration | `ineligibleForMigration` | `(source: Version, destination: Version)` |
| Misconfigured migration chain detected at runtime (cycle, self-loop, duplicate version, or non-ascending `Previous.version >= Self.version`) | `invalidMigrationChain` (or equivalent dedicated case) | `(version: Version, previousVersion: Version)` |

#### Passthrough Errors

- Missing/malformed `"version"` key or type -> underlying `DecodingError` propagates unchanged.
- Missing/malformed `"model"` payload for a resolved historical version -> underlying `DecodingError` propagates unchanged.
- Any error thrown by a consumer's `init(from previous:) throws` -> propagates unchanged.

---

## 4. Type-Safety Contract

### 4.1 Minimum Compile-Time Guarantees (MUST Preserve or Exceed)

The new implementation **MUST** enforce all of the following at compile time:

1. **Typed migration steps**: Each non-initial version declares its exact predecessor type `Previous` and migrates via `init(from previous: Previous) throws`, never via `Any` or untyped dictionaries.
2. **Version-family binding**: Every predecessor in a migration chain **MUST** share the exact same `Version` type (`Previous.Version == Self.Version`). Linking `NoteV2` to `SettingsV1` **MUST** fail to compile.
3. **Nominal version types**: Version identifiers are distinct nominal types conforming to `Version`, not raw `UInt`s. Comparing or mixing versions from different models **MUST** fail to compile.
4. **Envelope model constraint**: Wrapping a non-`Versionable` type in the envelope **MUST** fail to compile.
5. **Chain decodability**: Decoding an envelope **MUST** guarantee at compile time that every reachable model in the migration chain can be decoded from a `KeyedDecodingContainer`.
6. **Concurrency safety**: All `Version` types and all library error types are `Sendable`; the envelope is conditionally `Sendable where Model: Sendable`.

### 4.2 Original Implementation Defects (MUST Fix)

The original `CodeMonkeyApple` implementation contained the following defects and limitations that this recreation **MUST** resolve:

| Original Defect | Root Cause in `CodeMonkeyApple` | Required Fix |
| --- | --- | --- |
| **Stack overflow / infinite recursion** on unreachable versions | Earliest model used `typealias Previous = Self`; if `extract(from:)` returned `nil` (e.g., retired version still in `Version`/`Wrapper` or buggy `extract`), `Previous.migrate(from:)` recursed onto `Self` infinitely. | Terminate chains with `Never` (via `associatedtype Previous = Never`) and throw `ineligibleForMigration`; never recurse onto `Self`. |
| **Bogus `init(from previous: Self)`** on earliest models | Consequence of `Previous == Self`. | Earliest model must not expose a callable `init(from: Self)` (using `Previous == Never` makes the defaulted initializer vacuously uncallable). |
| **No cycle or monotonic-order guard** | `migrate(from:)` never verified `Previous.version < Self.version`. | Verify `Previous.version < Self.version` before every recursive step, guaranteeing mathematical termination in finite steps (since `UInt` is bounded below by `0`). |
| **Unused `ineligibleForMigration` error case** | Defined in `VersionMigrationError` but never thrown by the library. | Throw `ineligibleForMigration` when a valid `Version <= destination` is not present in the migration chain (and keep it public for consumer migrations). |
| **Missing `Sendable` / `Equatable` / `Hashable`** | `VersionableEnvelopeDecodingError` omitted `Sendable`; `CodableVersionableEnvelope` lacked conditional `Sendable`, `Equatable`, `Hashable`, and unconditionally required `Codable` even for encode-only/decode-only use. | Make all errors `Error & Equatable & Hashable & Sendable`; give envelope conditional `Encodable`, `Decodable`, `Equatable`, `Hashable`, `Sendable`. |
| **Global `RawRepresentable` extension pollution** | `RawRepresentable+Comparable.swift` extended *all* `RawRepresentable where RawValue: Comparable` globally. | Scope default `<` strictly to `extension Version`. |
| **External helper dependency (`SynthesizedIdentifiable`)** | `Version` inherited `CodeMonkeyApple.SynthesizedIdentifiable`. | Inherit `Hashable, Identifiable` directly on `Version` with default `public var id: Self { self }`. |

---

## 5. Reference: Original `CodeMonkeyApple` Implementation

This section summarizes the existing implementation in `CodeMonkeyApple` for provenance and exact compatibility reference.

### Source Inventory

The original feature spanned 7 files in `Sources/CodeMonkeyApple/Versionable/` plus 2 utility files:

1. `Version.swift`:
   ```swift
   public protocol Version:
       CaseIterable, Comparable, Codable, RawRepresentable, Sendable, SynthesizedIdentifiable
   where RawValue == UInt {}
   ```
2. `VersionableWrapper.swift`:
   ```swift
   public protocol VersionableWrapper {
       associatedtype Version: CodeMonkeyApple.Version
       var version: Version { get }
   }
   ```
3. `CodableVersionableWrapper.swift`:
   ```swift
   public protocol CodableVersionableWrapper: VersionableWrapper {
       static func deserialize<Key>(
           version: Version,
           from container: KeyedDecodingContainer<Key>,
           at key: Key
       ) throws -> Self
   }
   ```
4. `Versionable.swift`:
   - Requirements: `associatedtype Previous: Versionable where Previous.Wrapper == Wrapper`, `associatedtype Wrapper: VersionableWrapper`, `init(from previous: Previous) throws`, `static var version: Wrapper.Version { get }`, `static func extract(from wrapper: Wrapper) -> Self?`.
   - Default `migrate(from wrapper:)` checked `wrapper.version <= version`, called `extract(from: wrapper)`, and on `nil` called `try Self(from: Previous.migrate(from: wrapper))`.
   - Default `var modelVersion: Wrapper.Version { Self.version }`.
   - Convenience `extension Versionable where Previous == Self` provided `public init(from previous: Previous) { self = previous }`.
5. `CodableVersionableEnvelope.swift`:
   - `public struct CodableVersionableEnvelope<Model>: Encodable where Model: Codable & Versionable, Model.Wrapper: CodableVersionableWrapper`.
   - Stored properties `public let model: Model`, `public let version: Model.Wrapper.Version`; `public init(_ body: Model)` sets `version = Model.version`.
   - `CodingKeys: String, CodingKey` with `case model = "model"`, `case version = "version"`.
   - `Decodable` conformance decoded `UInt` for `.version`, guarded `<= Model.version.rawValue`, guarded `Model.Wrapper.Version(rawValue:)`, called `Model.migrate(from: Model.Wrapper.deserialize(version: decodedVersion, from: container, at: .model))`, and assigned `version = Model.version`.
6. `VersionableEnvelopeDecodingError.swift`:
   - `enum VersionableEnvelopeDecodingError: Error, Equatable` with `.sourceHasHigherVersionThanDestination(source: UInt, destination: UInt)`, `.versionUnknown(UInt)`, and static factory accepting `Version`.
7. `VersionMigrationError.swift`:
   - `enum VersionMigrationError<Wrapper: VersionableWrapper>: Error, Equatable, Sendable where Wrapper.Version: Sendable` with `.ineligibleForMigration(source:destination:)` and `.sourceHasHigherVersionThanDestination(source:destination:)` (plus 6 overload helpers accepting `Wrapper` or `Wrapper.Version`).
8. Helpers: `SynthesizedIdentifiable` (`Hashable, Identifiable` with `id: Self { self }`) and `RawRepresentable+Comparable` (`lhs.rawValue < rhs.rawValue`).

### Why the Original Used `VersionableWrapper` (and Its Trade-off)

In the 2021 implementation, `CodableVersionableEnvelope` decoded into a consumer-defined sum-type enum (`Wrapper`, e.g., `enum MyWrapper { case v1(V1); case v2(V2) }`) via `Wrapper.deserialize(version:from:at:)`, then walked the `Previous` chain calling `extract(from: wrapper)` until a version matched.

That design had two effects:
- **Benefit**: The compiler checked exhaustiveness of `switch version` in `Wrapper.deserialize` when a new `Version` case was added, and `Wrapper` decoupled `Versionable` from `Codable`.
- **Cost**: Every versioned model required a separate `Wrapper` enum, `var version`, `deserialize(version:from:at:)`, and `extract(from:)` on every model version—four places that could drift out of sync with `Model.version` and the `Previous` chain—while still failing to verify at compile time that every `Wrapper` case was reachable in the `Previous` chain.

---

## 6. Recommended Modern Swift 6 Architecture

The implementing agent **SHOULD** use **Direct Chain Dispatch with `Previous = Never`** and a **two-layer protocol split** (`Versionable` format-agnostic core + `DecodableVersionable` additive `Codable` layer). This preserves 100% file compatibility while eliminating the `Wrapper` enum boilerplate, requiring no custom sentinel or helper predecessor protocols, keeping `Versionable` completely independent of `Codable`, and closing every safety gap in Section 4.2.

### 6.1 Package and Symbol Naming

Because the module is named `VersionedModels` and source-level symbol compatibility with `CodeMonkeyApple` is not required, there is zero module/protocol name shadowing:

| Role | Name |
| --- | --- |
| **Package** | `swift-versioned-models` |
| **Library Product / Module** | `VersionedModels` |
| **Version enum protocol** | `ModelVersion` |
| **Format-agnostic model protocol** | `Versionable` |
| **Additive `Decodable` model protocol** | `DecodableVersionable` (plus optional `public typealias CodableVersionable = DecodableVersionable & Encodable`) |
| **Envelope struct** | `VersionedEnvelope<Model>` |
| **Envelope decoding error** | `VersionedEnvelopeDecodingError` |
| **Migration error** | `VersionMigrationError<Version>` |

> **Swift Naming / Shadowing Note**: Using `ModelVersion` for the version protocol avoids Swift's `associatedtype Version: Version` self-reference error when a protocol declares `associatedtype Version: ModelVersion`.

### 6.2 Core Types and Protocols (Verified Swift 6 Pattern)

> **How `Previous = Never` preserves compile-time safety across both layers**:
> Leave `associatedtype Previous = Never` unconstrained on `Versionable`, and declare the recursive dispatch hooks with **no unconstrained default implementation**:
>
> - On **`Versionable`** (format-agnostic): declare `_migrate` and `_collectReachableVersions` with defaults **only** in two mutually exclusive constrained extensions:
>   1. `extension Versionable where Previous == Never`
>   2. `extension Versionable where Previous: Versionable, Previous.Version == Version`
> - On **`DecodableVersionable`** (additive `Codable` layer): declare `_decodeAndMigrate` with defaults **only** in two mutually exclusive constrained extensions:
>   1. `extension DecodableVersionable where Previous == Never`
>   2. `extension DecodableVersionable where Previous: DecodableVersionable, Previous.Version == Version`
>
> This gives three compile-time guarantees with zero sub-protocol witness-table ambiguity (even if conformances are split across separate extensions):
> 1. Linking a predecessor from a different `ModelVersion` family fails to compile (`candidate would match if 'NoteVersion' was the same type as 'SettingsVersion'`).
> 2. Linking a `DecodableVersionable` model to a non-`DecodableVersionable` predecessor fails to compile (`candidate would match if 'NonDecodableV1' conformed to 'DecodableVersionable'`), guaranteeing transitive decodability across the entire chain.
> 3. Purely non-`Codable` models (e.g., holding closures or platform handles) can conform to `Versionable` and migrate in memory without touching `Codable`.

```swift
/// A version identifier for a family of versioned models.
public protocol ModelVersion:
    CaseIterable,
    Codable,
    Comparable,
    Hashable,
    Identifiable,
    RawRepresentable,
    Sendable
where RawValue == UInt {}

extension ModelVersion {
    public var id: Self { self }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

// MARK: - Layer 1: Format-Agnostic Versionable Core

/// A model belonging to a format-agnostic versioned migration chain.
public protocol Versionable {
    associatedtype Version: ModelVersion
    associatedtype Previous = Never

    /// The schema version represented by this model type.
    static var version: Version { get }

    /// Migrates an instance of the immediately preceding version into `Self`.
    /// (Alternatively `init(migratingFrom previous: Previous) throws` to avoid
    /// overload overlap with `Decodable.init(from:)`.)
    init(from previous: Previous) throws

    // Internal-facing protocol dispatch hooks (no unconstrained defaults).
    static func _migrate<Source: Versionable>(
        from source: Source,
        destinationVersion: Version
    ) throws -> Self where Source.Version == Version

    static func _collectReachableVersions() throws -> [Version]
}

extension Versionable {
    public var modelVersion: Version { Self.version }

    /// Migrates any model from the same version family up to `Self`.
    public static func migrate<Source: Versionable>(
        from source: Source
    ) throws -> Self where Source.Version == Version {
        try _migrate(from: source, destinationVersion: version)
    }
}

extension Versionable where Previous == Never {
    public init(from previous: Never) {
        switch previous {}
    }

    public static func _collectReachableVersions() throws -> [Version] {
        [version]
    }

    public static func _migrate<Source: Versionable>(
        from source: Source,
        destinationVersion: Version
    ) throws -> Self where Source.Version == Version {
        guard source.modelVersion <= version else {
            throw VersionMigrationError.sourceHasHigherVersionThanDestination(
                source: source.modelVersion,
                destination: destinationVersion
            )
        }
        guard let matched = source as? Self else {
            throw VersionMigrationError.ineligibleForMigration(
                source: source.modelVersion,
                destination: destinationVersion
            )
        }
        return matched
    }
}

extension Versionable where Previous: Versionable, Previous.Version == Version {
    public static func _collectReachableVersions() throws -> [Version] {
        guard Previous.version < version else {
            throw VersionMigrationError.invalidMigrationChain(
                version: version,
                previousVersion: Previous.version
            )
        }
        return try [version] + Previous._collectReachableVersions()
    }

    public static func _migrate<Source: Versionable>(
        from source: Source,
        destinationVersion: Version
    ) throws -> Self where Source.Version == Version {
        guard source.modelVersion <= version else {
            throw VersionMigrationError.sourceHasHigherVersionThanDestination(
                source: source.modelVersion,
                destination: destinationVersion
            )
        }
        if let matched = source as? Self {
            return matched
        }
        guard Previous.version < version else {
            throw VersionMigrationError.invalidMigrationChain(
                version: version,
                previousVersion: Previous.version
            )
        }
        let previous = try Previous._migrate(
            from: source,
            destinationVersion: destinationVersion
        )
        return try Self(from: previous)
    }
}

// MARK: - Layer 2: Additive Codable Decoding & Envelope

/// A `Versionable` model whose entire migration chain supports `Decodable` envelope decoding.
public protocol DecodableVersionable: Versionable, Decodable {
    static func _decodeAndMigrate<Key: CodingKey>(
        sourceVersion: Version,
        destinationVersion: Version,
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key
    ) throws -> Self
}

public typealias CodableVersionable = DecodableVersionable & Encodable

extension DecodableVersionable where Previous == Never {
    public static func _decodeAndMigrate<Key: CodingKey>(
        sourceVersion: Version,
        destinationVersion: Version,
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key
    ) throws -> Self {
        guard sourceVersion <= version else {
            throw VersionMigrationError.sourceHasHigherVersionThanDestination(
                source: sourceVersion,
                destination: destinationVersion
            )
        }
        guard sourceVersion == version else {
            throw VersionMigrationError.ineligibleForMigration(
                source: sourceVersion,
                destination: destinationVersion
            )
        }
        return try container.decode(Self.self, forKey: key)
    }
}

extension DecodableVersionable where Previous: DecodableVersionable, Previous.Version == Version {
    public static func _decodeAndMigrate<Key: CodingKey>(
        sourceVersion: Version,
        destinationVersion: Version,
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key
    ) throws -> Self {
        guard sourceVersion <= version else {
            throw VersionMigrationError.sourceHasHigherVersionThanDestination(
                source: sourceVersion,
                destination: destinationVersion
            )
        }
        if sourceVersion == version {
            return try container.decode(Self.self, forKey: key)
        }
        guard Previous.version < version else {
            throw VersionMigrationError.invalidMigrationChain(
                version: version,
                previousVersion: Previous.version
            )
        }
        let previous = try Previous._decodeAndMigrate(
            sourceVersion: sourceVersion,
            destinationVersion: destinationVersion,
            from: container,
            forKey: key
        )
        return try Self(from: previous)
    }
}
```

> **Implementation Details**:
> - Threading `destinationVersion` through recursive calls ensures that if a retired version falls off the end of the chain at the earliest version (`Previous == Never`), the thrown `ineligibleForMigration` error reports the caller's actual destination (e.g., `.v3`), not the earliest version (`.v2`).
> - `init(from previous: Never)` **MUST** use `switch previous {}` (an empty body fails Swift's definite-initialization check in Swift 6).
> - Because `DecodableVersionable` does not override any requirement of `Versionable`, splitting `extension Model: Versionable` and `extension Model: DecodableVersionable` across extensions works with zero witness-table ambiguity.
> - Historical models only need `DecodableVersionable` (not `Encodable`); `VersionedEnvelope` conforms to `Encodable` conditionally `where Model: Encodable` and to `Decodable` conditionally `where Model: DecodableVersionable`.

#### Envelope

```swift
public struct VersionedEnvelope<Model: Versionable> {
    public let model: Model

    public var version: Model.Version {
        Model.version
    }

    public init(_ model: Model) {
        self.model = model
    }

    public enum CodingKeys: String, CodingKey {
        case model = "model"
        case version = "version"
    }
}

extension VersionedEnvelope: Encodable where Model: Encodable {
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(model, forKey: .model)
        try container.encode(Model.version.rawValue, forKey: .version)
    }
}

extension VersionedEnvelope: Decodable where Model: DecodableVersionable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersionRawValue = try container.decode(Model.Version.RawValue.self, forKey: .version)

        guard decodedVersionRawValue <= Model.version.rawValue else {
            throw VersionedEnvelopeDecodingError.sourceHasHigherVersionThanDestination(
                source: decodedVersionRawValue,
                destination: Model.version.rawValue
            )
        }

        guard let decodedVersion = Model.Version(rawValue: decodedVersionRawValue) else {
            throw VersionedEnvelopeDecodingError.versionUnknown(decodedVersionRawValue)
        }

        model = try Model._decodeAndMigrate(
            sourceVersion: decodedVersion,
            destinationVersion: Model.version,
            from: container,
            forKey: .model
        )
    }
}

extension VersionedEnvelope: Equatable where Model: Equatable {}
extension VersionedEnvelope: Hashable where Model: Hashable {}
extension VersionedEnvelope: Sendable where Model: Sendable {}
```

> **Critical Check**: Because `version` is a computed property on `VersionedEnvelope`, `Encodable` **MUST** implement `encode(to:)` explicitly—synthesized `Encodable` omits computed properties and would silently drop `"version"` from the wire format!

#### Chain Validation Helper

Because Direct Chain Dispatch removes the `Wrapper.deserialize` switch, the library **SHOULD** provide a chain-validation helper (e.g., `Model.validateMigrationChain() throws`) on `Versionable` built on `_collectReachableVersions()` so consumers can verify their entire `Version.allCases` coverage in a one-line unit test:

- Walks the `Previous` chain from `Self` down to `Previous == Never`.
- Verifies strict descending order at every link (throwing `invalidMigrationChain` on cycles, duplicates, or reversed versions).
- Verifies that every case in `Version.allCases` with `version <= Self.version` (or all cases in `Version.allCases`, via an explicit policy/parameter) is reachable in the chain.
- Throws a descriptive structured error listing any missing or misordered versions.

### 6.3 Consumer Ergonomics Examples

#### Codable Persistence (`v1 -> v2 -> v3`)

```swift
import VersionedModels

enum NoteVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
}

// Earliest version: Previous defaults to Never.
// No typealias or init(from:) required.
struct NoteV1: Codable, Equatable, Sendable {
    let text: String
}

extension NoteV1: DecodableVersionable {
    static let version: NoteVersion = .v1
}

// Defining conformance in an extension preserves the struct's synthesized memberwise init.
// Swift infers Previous == NoteV1 from init(from:).
struct NoteV2: Codable, Equatable, Sendable {
    let title: String
    let body: String
}

extension NoteV2: DecodableVersionable {
    static let version: NoteVersion = .v2

    init(from previous: NoteV1) {
        self.title = "Untitled"
        self.body = previous.text
    }
}

// Throwing migration example.
struct NoteV3: Codable, Equatable, Sendable {
    let title: String
    let body: String
    let tags: [String]
}

extension NoteV3: DecodableVersionable {
    static let version: NoteVersion = .v3

    init(from previous: NoteV2) throws {
        guard !previous.body.isEmpty else {
            throw NoteMigrationError.emptyBody
        }
        self.title = previous.title
        self.body = previous.body
        self.tags = []
    }
}

// Encoding latest:
let data = try JSONEncoder().encode(VersionedEnvelope(noteV3))

// Decoding any historical v1/v2/v3 file automatically migrates to NoteV3:
let envelope = try JSONDecoder().decode(VersionedEnvelope<NoteV3>.self, from: data)
let latestNote: NoteV3 = envelope.model

// In-memory multi-hop migration:
let migrated = try NoteV3.migrate(from: noteV1)
```

#### Format-Agnostic (Non-`Codable`) Migration

```swift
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

    init(from previous: ActionV1) {
        let oldRun = previous.run
        self.run = { "value=\(oldRun())" }
    }
}

let migratedAction = try ActionV2.migrate(from: ActionV1(run: { 42 }))
```

---

## 7. Package and Engineering Requirements

- **Swift toolchain & language mode**: Swift 6 (`swift-tools-version: 6.2`, or `6.0` if wider toolchain compatibility is desired by the factory) with Swift 6 strict concurrency enabled and zero compiler warnings.
- **Dependencies**: Zero external Swift package dependencies. The library target **MUST NOT** import `Foundation` (pure Swift standard library only); `Foundation` is used only in the test target for `JSONEncoder`/`JSONDecoder` and `PropertyListEncoder`/`PropertyListDecoder`.
- **Platform support**: No UI-framework (`UIKit`/`AppKit`/`SwiftUI`) imports. Should build cleanly on macOS, iOS, watchOS, tvOS, visionOS, and Linux.
- **Modern Swift syntax**: Use `any Encoder` / `any Decoder`, typed/clean access control, conditional conformances, and clear `///` DocC documentation comments on every public declaration (including thrown error contracts).
- **Documentation**: Include a concise `README.md` covering installation, quick start (both format-agnostic `Versionable` and `Codable` `VersionedEnvelope` v1 -> v2 -> v3), wire format guarantee, error handling, and chain-validation testing.
- **Typealias convenience**: Provide `public typealias CodableVersionable = DecodableVersionable & Encodable` for models declared directly as `CodableVersionable`, while documenting that types already conforming to `Codable` simply add `extension MyModel: DecodableVersionable` to avoid redundant `Encodable` conformance warnings.

---

## 8. Verification and Test Suite Specification

Tests **MUST** use **Swift Testing** (`import Testing`, `@Suite`, `@Test`, `#expect`, `#require`) and pass cleanly via `swift test` with zero warnings.

### 8.1 Golden File-Compatibility Tests (Mandatory)

Verify exact byte/structure compatibility against literal payloads produced by `CodeMonkeyApple`'s `CodableVersionableEnvelope`:

1. **Decode `CodeMonkeyApple` `TimeIntervalSelection` JSON fixture**:
   ```json
   {"model":{"builtIn":{"_0":300}},"version":1}
   ```
   Verify it decodes to `TimeIntervalSelection.builtIn(300)` with `envelope.version == .v1`.
2. **Encode `TimeIntervalSelection` and verify JSON object structure**:
   Verify encoded JSON contains top-level keys `"model"` and `"version"` (and no other keys), `"version"` is JSON number `1`, and `"model"` matches `TimeIntervalSelection`'s direct encoding.
3. **Decode `CodeMonkeyApple` multi-version struct `v1` JSON fixture into `v3`**:
   ```json
   {"model":{"text":"hello"},"version":1}
   ```
   Verify it migrates `v1 -> v2 -> v3`, produces the expected `v3` value, sets `envelope.version == .v3`, and when re-encoded outputs `"version": 3` with the `v3` payload directly under `"model"`.
4. **PropertyList round-trips**:
   Verify both `.xml` and `.binary` formats via `PropertyListEncoder` / `PropertyListDecoder` for same-version and multi-hop migrations.
5. **Key-order and key-strategy resilience**:
   - Decode JSON with `"model"` before `"version"` and `"version"` before `"model"`.
   - Decode JSON containing extra unknown top-level envelope keys (must ignore them).
   - Round-trip with `JSONEncoder.KeyEncodingStrategy.convertToSnakeCase` and `JSONDecoder.KeyDecodingStrategy.convertFromSnakeCase`.

### 8.2 Migration Semantics Tests

- Single-version (`v1`) encode/decode round-trip.
- Multi-hop (`v1 -> v2 -> v3`) verifies every intermediate `init(from:)` executes in exact ascending order (e.g., observable transformation or step log).
- Partial-hop (`v2 -> v3`) executes only `v2 -> v3`.
- Same-version (`v3 -> v3`) decodes directly and does **not** invoke `init(from:)`.
- Non-contiguous / gapped version raw values (e.g., `v1 = 1, v2 = 10, v3 = 20`) and zero-based versions (`v0 = 0, v1 = 1`).
- Throwing migration (`init(from:) throws`): custom consumer error propagates unchanged from both `JSONDecoder.decode` and `Model.migrate(from:)`.
- In-memory `Model.migrate(from:)`: same-version (`v3 -> v3`), single-hop (`v2 -> v3`), multi-hop (`v1 -> v3`), and higher-version rejection (`v3 -> v1` throws `sourceHasHigherVersionThanDestination`).
- Format-agnostic (non-`Codable`) `Versionable` migration: models containing non-`Codable` stored properties (e.g., closures) migrating across versions via `Model.migrate(from:)` and validated via `validateMigrationChain()`.
- Split-extension conformance: models declaring `extension Model: Versionable` separately from `extension Model: DecodableVersionable` decode and migrate identically with no witness-table issues.
- Non-struct model payloads: enums with associated values, primitive-backed `Codable` models, array-backed `Codable` models.

### 8.3 Error Discrimination and Forward-Compatibility Tests

| Test Case | Input | Expected Error |
| --- | --- | --- |
| Future version unknown to enum, incompatible `"model"` shape | `{"version": 99, "model": "not-an-object"}` decoded as `v3` | `sourceHasHigherVersionThanDestination(source: 99, destination: 3)` |
| Future version unknown to enum, missing `"model"` key | `{"version": 99}` decoded as `v3` | `sourceHasHigherVersionThanDestination(source: 99, destination: 3)` |
| Future version at `UInt.max` boundary | `{"version": 18446744073709551615, "model": {}}` decoded as `v3` | `sourceHasHigherVersionThanDestination(source: UInt.max, destination: 3)` |
| Higher version known in enum decoded into older destination | `{"version": 3, "model": {...}}` decoded as `v2` | `sourceHasHigherVersionThanDestination(source: 3, destination: 2)` |
| Unknown version below destination (`0` when earliest is `1`) | `{"version": 0, "model": "anything"}` decoded as `v3` | `versionUnknown(0)` |
| Unknown gap version between cases (`2` when enum has `1, 3`) | `{"version": 2, "model": "anything"}` decoded as `v3` | `versionUnknown(2)` |
| Retired/unreachable version (valid enum case `.v1`, chain stops at `V2`) | `{"version": 1, "model": {...}}` decoded as `v3` | `ineligibleForMigration(source: .v1, destination: .v3)` (must NOT stack-overflow) |
| Negative version number | `{"version": -1, "model": {}}` | `DecodingError` |
| Wrong `"version"` type (string) | `{"version": "1", "model": {}}` | `DecodingError.typeMismatch` |
| Missing `"version"` key | `{"model": {}}` | `DecodingError.keyNotFound` |
| Valid version, missing `"model"` key | `{"version": 1}` | `DecodingError.keyNotFound` |
| Valid version, corrupt `"model"` payload | `{"version": 1, "model": {"wrong": true}}` | `DecodingError` |

### 8.4 Chain Integrity, Composition, and Concurrency Tests

- **Misconfigured chains**:
  - Self-referential chain (`V1.Previous == V1`) -> throws `invalidMigrationChain` (no stack overflow).
  - Cyclic chain (`V2.Previous == V3`, `V3.Previous == V2`) -> throws `invalidMigrationChain` (no stack overflow).
  - Duplicate version numbers across distinct types (`V2.version == .v1`, `V1.version == .v1`) -> throws `invalidMigrationChain`.
  - Reversed version order (`V2.version == .v1`, `V1.version == .v2`) -> throws `invalidMigrationChain`.
- **Chain validation helper**:
  - Passes for complete strictly ascending chain.
  - Fails with actionable error when a `Version.allCases` case is missing from the chain or chain order is invalid.
- **Composition**:
  - Envelope nested as a property inside a larger `Codable` struct.
  - Array of envelopes containing mixed `v1`, `v2`, and `v3` payloads decoded in a single `JSONDecoder.decode([Envelope<V3>].self, from:)` call.
- **Conformances & Swift 6 concurrency**:
  - `Version`: `<`, `==`, `Hashable`, `Identifiable` (`id == self`), `CaseIterable`, `Codable`, `Sendable`.
  - `Envelope`: `Equatable`, `Hashable`, `Sendable` (verified by passing across an `async` / `Task` isolation boundary under Swift 6 strict concurrency).
  - Errors: `Equatable`, `Hashable`, `Sendable`.

---

## 9. Agent Discretion and Open Inputs

### Left to Implementing Agent Discretion

- **Internal file organization** (e.g., one primary type per file, `Errors/` subfolder).
- **Minor API polish**: Source-level symbol compatibility with `CodeMonkeyApple` is **not** required. Follow the Section 6.1 naming table (`VersionedModels`, `ModelVersion`, `Versionable`, `DecodableVersionable`, `VersionedEnvelope`, `VersionedEnvelopeDecodingError`, `VersionMigrationError`); the agent **MAY** choose between `init(from previous:)` and `init(migratingFrom previous:)` if one reads cleaner with `Decodable`.
- **Extra conveniences**: Optional helpers such as `ModelVersion.earliest` / `ModelVersion.latest` or `CustomStringConvertible` error descriptions are welcome if they keep the API surface small and idiomatic.

### Remaining Inputs for Package Factory Defaults

- **Minimum deployment targets** in `Package.swift` (if restricting beyond Swift 6 defaults, e.g., iOS 16+ / macOS 13+ vs iOS 26+ / macOS 26+).
- **License and repository metadata** (e.g., MIT, author).
