/// A ``Versionable`` model whose migration chain can be decoded from `Codable` data.
///
/// Every predecessor in the chain must also conform to `DecodableVersionable` within the same
/// ``ModelVersion`` family. Historical models only need `DecodableVersionable`, not `Encodable`.
/// For a type that already conforms to `Codable`, conform to `DecodableVersionable` rather than
/// ``CodableVersionable`` (applying `CodableVersionable` to an already-`Codable` type is a compile
/// error due to redundant `Encodable` conformance), and place conformances that declare
/// ``Versionable/init(migratingFrom:)`` in an extension to preserve Swift's synthesized memberwise
/// initializer.
public protocol DecodableVersionable<Version>: Decodable, Versionable {
    /// Decodes the model stored at `sourceVersion` from `source` and migrates it forward to `Self`.
    ///
    /// Library implementation detail. Do not implement or call directly.
    ///
    /// - Parameters:
    ///   - sourceVersion: The validated schema version recorded for the encoded payload.
    ///   - source: The storage holding the encoded model payload.
    ///   - destination: The version of the destination model requested by the caller.
    /// - Returns: A decoded and migrated instance of `Self`.
    /// - Throws: ``VersionMigrationError``, any `DecodingError`, or any error thrown by a migration initializer.
    static func _decode(
        version sourceVersion: Version,
        from source: inout _VersionedModelSource,
        to destination: Version
    ) throws -> Self
}

/// A convenience composition of ``DecodableVersionable`` and `Encodable` for models declared directly as both.
///
/// Types that already conform to `Codable` must conform to ``DecodableVersionable`` directly rather than
/// `CodableVersionable`, because re-declaring `Encodable` conformance on an already-`Codable` type is a
/// compile error in Swift.
public typealias CodableVersionable = DecodableVersionable & Encodable

/// A custom decoding source that decodes a single concrete model type on demand.
///
/// Conform to `VersionedModelDecoder` when a custom ``VersionedPayloadFormat`` stores the encoded model
/// inside a representation that is not itself a Swift `Decoder` (such as a nested JSON string or a
/// Base64-encoded binary blob), then pass an instance to ``DecodableVersionable/decode(rawVersion:using:)-4qzvu``
/// (or its `inout` overload ``DecodableVersionable/decode(rawVersion:using:)-13fc4`` to observe mutations).
public protocol VersionedModelDecoder {
    /// Decodes a model of the specified concrete type from this source.
    ///
    /// - Parameter type: The historical or destination model type selected by the migration chain.
    /// - Returns: A decoded instance of `Model`.
    /// - Throws: Any error encountered while decoding `Model`.
    mutating func decode<Model>(_ type: Model.Type) throws -> Model where Model: Decodable
}

/// Type-erased model payload storage threaded through ``DecodableVersionable/_decode(version:from:to:)``.
///
/// Library implementation detail.
public struct _VersionedModelSource {
    @usableFromInline
    enum Storage {
        case custom(any VersionedModelDecoder)
        case decoder(any Decoder)
        case empty
        case envelope(KeyedDecodingContainer<VersionedPayloadFormats.Envelope.CodingKeys>)
        case named(KeyedDecodingContainer<_VersionedPayloadCodingKey>, _VersionedPayloadCodingKey)
        case unkeyed(any UnkeyedDecodingContainer)
    }

    @usableFromInline var storage: Storage

    @inlinable
    init(storage: Storage) {
        self.storage = storage
    }

    @inlinable
    mutating func _decode<Model>(_ type: Model.Type) throws -> Model where Model: Decodable {
        switch storage {
        case .custom(var modelDecoder):
            storage = .empty

            defer {
                storage = .custom(modelDecoder)
            }

            return try modelDecoder.decode(type)
        case .decoder(let decoder):
            return try Model(from: decoder)
        case .empty:
            preconditionFailure("Attempted to decode from an empty _VersionedModelSource.")
        case .envelope(let container):
            return try container.decode(type, forKey: .model)
        case .named(let container, let key):
            return try container.decode(type, forKey: key)
        case .unkeyed(var container):
            storage = .empty

            defer {
                storage = .unkeyed(container)
            }

            return try container.decode(type)
        }
    }

    @inlinable
    mutating func _takeCustomDecoder<ModelDecoder>(
        as _: ModelDecoder.Type
    ) -> ModelDecoder where ModelDecoder: VersionedModelDecoder {
        guard case .custom(let modelDecoder) = storage, let typed = modelDecoder as? ModelDecoder else {
            preconditionFailure("The source was not created from a \(ModelDecoder.self) decoder.")
        }

        storage = .empty

        return typed
    }

    @inlinable
    mutating func _takeUnkeyedContainer() -> any UnkeyedDecodingContainer {
        guard case .unkeyed(let container) = storage else {
            preconditionFailure("The source was not created from an unkeyed container.")
        }

        storage = .empty

        return container
    }

    @inlinable
    mutating func _takeUnkeyedContainer<Container>(
        as _: Container.Type
    ) -> Container where Container: UnkeyedDecodingContainer {
        guard case .unkeyed(let container) = storage, let typed = container as? Container else {
            preconditionFailure("The source was not created from a \(Container.self) container.")
        }

        storage = .empty

        return typed
    }
}

@usableFromInline
struct _KeyedContainerModelSource<Key>: VersionedModelDecoder where Key: CodingKey {
    @usableFromInline let container: KeyedDecodingContainer<Key>
    @usableFromInline let key: Key

    @inlinable
    init(container: KeyedDecodingContainer<Key>, key: Key) {
        self.container = container
        self.key = key
    }

    @inlinable
    func decode<Model>(_ type: Model.Type) throws -> Model where Model: Decodable {
        try container.decode(type, forKey: key)
    }
}

extension DecodableVersionable {
    /// Validates a raw version number read from a payload before decoding a model.
    ///
    /// Call this helper in a custom ``VersionedPayloadFormat`` when you need to reject future or unknown
    /// versions before doing expensive work (such as decoding a nested blob) or to inspect the resolved
    /// ``Versionable/Version`` case before deciding how to read the model payload.
    ///
    /// - Parameter rawValue: The raw unsigned integer version number read from the payload.
    /// - Returns: The resolved ``Versionable/Version`` case matching `rawValue`.
    /// - Throws: ``VersionedPayloadDecodingError/sourceHasHigherVersionThanDestination(source:destination:)-enum.case``
    ///   if `rawValue` is greater than `Self.version.rawValue`, or
    ///   ``VersionedPayloadDecodingError/versionUnknown(_:)`` if `rawValue` does not match any case of
    ///   ``Versionable/Version``.
    @inlinable
    public static func validateVersion(rawValue: UInt) throws(VersionedPayloadDecodingError) -> Version {
        guard rawValue <= version.rawValue else {
            throw .sourceHasHigherVersionThanDestination(
                source: rawValue,
                destination: version.rawValue
            )
        }

        guard let sourceVersion = Version(rawValue: rawValue) else {
            throw .versionUnknown(rawValue)
        }

        return sourceVersion
    }

    /// Decodes the model stored under `key` at `rawVersion` and migrates it forward to `Self`.
    ///
    /// `rawVersion` is validated via ``validateVersion(rawValue:)`` before reading `key`. When the
    /// resolved version matches `Self.version`, `Self` is decoded directly without invoking any migration
    /// initializer.
    ///
    /// - Parameters:
    ///   - rawVersion: The raw version number read from the payload.
    ///   - container: The keyed decoding container holding the encoded model.
    ///   - key: The coding key where the model payload is stored.
    /// - Returns: A decoded and migrated instance of `Self`.
    /// - Throws: ``VersionedPayloadDecodingError`` for future or unknown versions, ``VersionMigrationError``
    ///   for unreachable versions or non-ascending inspected links, any `DecodingError` from decoding the
    ///   model, or any error thrown by a migration initializer.
    @inlinable
    @inline(always)
    public static func decode<Key>(
        rawVersion: UInt,
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key
    ) throws -> Self where Key: CodingKey {
        var source = _VersionedModelSource(
            storage: .custom(_KeyedContainerModelSource(container: container, key: key))
        )

        return try _decode(rawVersion: rawVersion, from: &source)
    }

    /// Decodes the model stored at `rawVersion` directly from `decoder` and migrates it forward to `Self`.
    ///
    /// Use this entry point for flattened payload formats where the version metadata sits alongside the
    /// model's own keys in the same container.
    ///
    /// - Parameters:
    ///   - rawVersion: The raw version number read from the payload.
    ///   - decoder: The decoder positioned at the encoded model.
    /// - Returns: A decoded and migrated instance of `Self`.
    /// - Throws: ``VersionedPayloadDecodingError`` for future or unknown versions, ``VersionMigrationError``
    ///   for unreachable versions or non-ascending inspected links, any `DecodingError` from decoding the
    ///   model, or any error thrown by a migration initializer.
    @inlinable
    @inline(always)
    public static func decode(rawVersion: UInt, from decoder: any Decoder) throws -> Self {
        var source = _VersionedModelSource(storage: .decoder(decoder))

        return try _decode(rawVersion: rawVersion, from: &source)
    }

    /// Decodes the next element of `container` as the model stored at `rawVersion` and migrates it forward to `Self`.
    ///
    /// On success, `container` advances past the decoded model element so any trailing elements can be read.
    /// If version validation or chain dispatch fails, the model element is not read.
    ///
    /// - Parameters:
    ///   - rawVersion: The raw version number read from the payload.
    ///   - container: The unkeyed decoding container whose next element is the encoded model.
    /// - Returns: A decoded and migrated instance of `Self`.
    /// - Throws: ``VersionedPayloadDecodingError`` for future or unknown versions, ``VersionMigrationError``
    ///   for unreachable versions or non-ascending inspected links, any `DecodingError` from decoding the
    ///   model, or any error thrown by a migration initializer.
    @inlinable
    @inline(always)
    public static func decode(
        rawVersion: UInt,
        from container: inout any UnkeyedDecodingContainer
    ) throws -> Self {
        var source = _VersionedModelSource(storage: .unkeyed(consume container))

        defer {
            container = source._takeUnkeyedContainer()
        }

        return try _decode(rawVersion: rawVersion, from: &source)
    }

    /// Decodes the next element of a typed unkeyed `container` as the model stored at `rawVersion` and migrates it forward to `Self`.
    ///
    /// Use this overload when holding a concrete generic `Container: UnkeyedDecodingContainer` value.
    /// On success, `container` advances past the decoded model element so any trailing elements can be read.
    /// If version validation or chain dispatch fails, the model element is not read.
    ///
    /// - Parameters:
    ///   - rawVersion: The raw version number read from the payload.
    ///   - container: The unkeyed decoding container whose next element is the encoded model.
    /// - Returns: A decoded and migrated instance of `Self`.
    /// - Throws: ``VersionedPayloadDecodingError`` for future or unknown versions, ``VersionMigrationError``
    ///   for unreachable versions or non-ascending inspected links, any `DecodingError` from decoding the
    ///   model, or any error thrown by a migration initializer.
    @inlinable
    @inline(always)
    public static func decode<Container>(
        rawVersion: UInt,
        from container: inout Container
    ) throws -> Self where Container: UnkeyedDecodingContainer {
        var source = _VersionedModelSource(storage: .unkeyed(consume container))

        defer {
            container = source._takeUnkeyedContainer(as: Container.self)
        }

        return try _decode(rawVersion: rawVersion, from: &source)
    }

    /// Decodes the model stored at `rawVersion` using a custom ``VersionedModelDecoder`` and migrates it forward to `Self`.
    ///
    /// Use this overload when your decoder does not need to return mutated state to the caller.
    ///
    /// - Parameters:
    ///   - rawVersion: The raw version number read from the payload.
    ///   - modelDecoder: A custom decoding source invoked only after `rawVersion` passes validation.
    /// - Returns: A decoded and migrated instance of `Self`.
    /// - Throws: ``VersionedPayloadDecodingError`` for future or unknown versions, ``VersionMigrationError``
    ///   for unreachable versions or non-ascending inspected links, any error thrown by `modelDecoder`, or
    ///   any error thrown by a migration initializer.
    @inlinable
    @inline(always)
    public static func decode<ModelDecoder>(
        rawVersion: UInt,
        using modelDecoder: ModelDecoder
    ) throws -> Self where ModelDecoder: VersionedModelDecoder {
        var mutableDecoder = modelDecoder

        return try decode(rawVersion: rawVersion, using: &mutableDecoder)
    }

    /// Decodes the model stored at `rawVersion` using a mutable ``VersionedModelDecoder`` and migrates it forward to `Self`.
    ///
    /// - Parameters:
    ///   - rawVersion: The raw version number read from the payload.
    ///   - modelDecoder: A custom decoding source invoked only after `rawVersion` passes validation; mutations are written back on return or throw.
    /// - Returns: A decoded and migrated instance of `Self`.
    /// - Throws: ``VersionedPayloadDecodingError`` for future or unknown versions, ``VersionMigrationError``
    ///   for unreachable versions or non-ascending inspected links, any error thrown by `modelDecoder`, or
    ///   any error thrown by a migration initializer.
    @inlinable
    @inline(always)
    public static func decode<ModelDecoder>(
        rawVersion: UInt,
        using modelDecoder: inout ModelDecoder
    ) throws -> Self where ModelDecoder: VersionedModelDecoder {
        var source = _VersionedModelSource(storage: .custom(consume modelDecoder))

        defer {
            modelDecoder = source._takeCustomDecoder(as: ModelDecoder.self)
        }

        return try _decode(rawVersion: rawVersion, from: &source)
    }

    @inlinable
    @inline(always)
    static func _decode(rawVersion: UInt, from source: inout _VersionedModelSource) throws -> Self {
        let sourceVersion = try validateVersion(rawValue: rawVersion)

        return try _decode(version: sourceVersion, from: &source, to: version)
    }
}

extension DecodableVersionable where Previous == Never {
    /// Decodes this earliest model directly when `sourceVersion` matches `Self.version`.
    ///
    /// Library implementation detail.
    ///
    /// - Parameters:
    ///   - sourceVersion: The validated schema version recorded for the encoded payload.
    ///   - source: The storage holding the encoded model payload.
    ///   - destination: The version of the destination model requested by the caller.
    /// - Returns: A decoded instance of `Self`.
    /// - Throws: ``VersionMigrationError/ineligibleForMigration(source:destination:)`` if `sourceVersion` does not
    ///   match `Self.version`, or any error thrown while decoding `Self`.
    @inlinable
    public static func _decode(
        version sourceVersion: Version,
        from source: inout _VersionedModelSource,
        to destination: Version
    ) throws -> Self {
        guard sourceVersion.rawValue == version.rawValue else {
            throw VersionMigrationError.ineligibleForMigration(
                source: sourceVersion,
                destination: destination
            )
        }

        return try source._decode(Self.self)
    }
}

extension DecodableVersionable where Previous: DecodableVersionable, Previous.Version == Version {
    /// Decodes a model at `sourceVersion` and migrates it forward through `Previous` into `Self`.
    ///
    /// Library implementation detail.
    ///
    /// - Parameters:
    ///   - sourceVersion: The validated schema version recorded for the encoded payload.
    ///   - source: The storage holding the encoded model payload.
    ///   - destination: The version of the destination model requested by the caller.
    /// - Returns: A decoded and migrated instance of `Self`.
    /// - Throws: ``VersionMigrationError`` for unreachable versions or non-ascending inspected links, any error
    ///   thrown while decoding the model at `sourceVersion`, or any error thrown by a migration initializer.
    @inlinable
    public static func _decode(
        version sourceVersion: Version,
        from source: inout _VersionedModelSource,
        to destination: Version
    ) throws -> Self {
        if sourceVersion.rawValue == version.rawValue {
            return try source._decode(Self.self)
        }

        guard Previous.version.rawValue < version.rawValue else {
            throw VersionMigrationError.invalidMigrationChain(
                version: version,
                previousVersion: Previous.version
            )
        }

        return try Self(
            migratingFrom: Previous._decode(version: sourceVersion, from: &source, to: destination)
        )
    }
}

extension DecodableVersionable {
    /// Unavailable fallback preventing conformances whose `Previous` is neither `Never` nor a same-family `DecodableVersionable`.
    ///
    /// Library implementation detail.
    ///
    /// - Parameters:
    ///   - sourceVersion: The validated schema version recorded for the encoded payload.
    ///   - source: The storage holding the encoded model payload.
    ///   - destination: The version of the destination model requested by the caller.
    /// - Returns: A decoded instance of `Self`.
    /// - Throws: ``VersionMigrationError/ineligibleForMigration(source:destination:)`` if `sourceVersion` does not
    ///   match `Self.version`, or any error thrown while decoding `Self`.
    @available(
        *,
        unavailable,
        message:
            "'Previous' must conform to 'DecodableVersionable' with the same 'Version' type so every historical payload can be decoded"
    )
    @inlinable
    public static func _decode(
        version sourceVersion: Version,
        from source: inout _VersionedModelSource,
        to destination: Version
    ) throws -> Self {
        guard sourceVersion.rawValue == version.rawValue else {
            throw VersionMigrationError.ineligibleForMigration(
                source: sourceVersion,
                destination: destination
            )
        }

        return try source._decode(Self.self)
    }
}
