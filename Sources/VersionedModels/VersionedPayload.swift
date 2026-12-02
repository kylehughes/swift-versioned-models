/// A coder-agnostic persistence wrapper that pairs a versioned model with its schema version in a chosen wire format.
///
/// Use ``VersionedEnvelope`` for the default `"version"` / `"model"` keyed envelope, ``FlattenedVersionedPayload``
/// to store `"version"` beside the model's own keys, ``UnkeyedVersionedPayload`` for a compact `[version, model]`
/// representation, or supply any custom ``VersionedPayloadFormat``.
///
/// When decoding, `Format` validates the raw version before reading the model, decodes the historical model
/// type for the recorded version, migrates it forward to `Model`, and exposes ``version`` equal to `Model.version`
/// so re-encoding upgrades the stored representation.
public struct VersionedPayload<Model, Format> where Model: Versionable, Format: VersionedPayloadFormat {
    /// The wrapped model at the destination schema version.
    public let model: Model

    /// Creates a payload wrapping `model`.
    ///
    /// - Parameter model: The model value to wrap.
    @inlinable
    public init(_ model: Model) {
        self.model = model
    }

    /// Creates a payload wrapping `model` with an explicit wire format type.
    ///
    /// - Parameters:
    ///   - model: The model value to wrap.
    ///   - format: The ``VersionedPayloadFormat`` used when encoding or decoding this payload.
    @inlinable
    public init(_ model: Model, format: Format.Type) {
        self.model = model
    }

    /// The destination schema version of ``model``, always equal to `Model.version`.
    @inlinable
    public var version: Model.Version {
        Model.version
    }

    /// Returns a payload in the same format wrapping ``model`` migrated forward to `destinationType`.
    ///
    /// - Parameter destinationType: The target model type in the same ``ModelVersion`` family. Defaults to
    ///   `Destination.self` and may be omitted when inferred from context.
    /// - Returns: A ``VersionedPayload`` wrapping the migrated model in `Format`.
    /// - Throws: Any error thrown by ``Versionable/migrate(from:)``.
    @inlinable
    public func migrated<Destination>(
        to destinationType: Destination.Type = Destination.self
    ) throws -> VersionedPayload<Destination, Format>
    where Destination: Versionable, Destination.Version == Model.Version {
        VersionedPayload<Destination, Format>(try destinationType.migrate(from: model))
    }
}

/// A payload in the default format: a keyed container with `"version"` and `"model"`.
public typealias VersionedEnvelope<Model> = VersionedPayload<Model, VersionedPayloadFormats.Envelope>
where Model: Versionable

/// A payload that stores `"version"` alongside the model's own keys.
///
/// Every model in the migration chain must use a keyed container and avoid a colliding `"version"` key;
/// see ``FlattenedVersionedPayloadFormat`` for the full preconditions.
public typealias FlattenedVersionedPayload<Model> = VersionedPayload<Model, VersionedPayloadFormats.Flattened>
where Model: Versionable

/// A payload that stores the raw version number followed by the model in an unkeyed container.
public typealias UnkeyedVersionedPayload<Model> = VersionedPayload<Model, VersionedPayloadFormats.Unkeyed>
where Model: Versionable

extension VersionedPayload where Format == VersionedPayloadFormats.Envelope {
    /// The keyed container keys used for encoding and decoding a ``VersionedEnvelope``.
    public typealias CodingKeys = VersionedPayloadFormats.Envelope.CodingKeys
}

extension VersionedPayload: CustomDebugStringConvertible {
    /// A textual representation of the payload showing its version and wrapped model.
    @inlinable
    public var debugDescription: String {
        "VersionedPayload(version: \(String(reflecting: version)), model: \(String(reflecting: model)))"
    }
}

extension VersionedPayload: Decodable where Model: DecodableVersionable {
    /// Decodes a payload in `Format` and migrates its model forward to `Model`.
    ///
    /// - Parameter decoder: The decoder to read data from.
    /// - Throws: ``VersionedPayloadDecodingError`` for future or unknown versions, ``VersionMigrationError``
    ///   for unreachable versions or non-ascending inspected links, any `DecodingError`, or any error thrown
    ///   by a migration initializer.
    @inlinable
    public init(from decoder: any Decoder) throws {
        model = try Format.decode(Model.self, from: decoder)
    }
}

extension VersionedPayload: Encodable where Model: Encodable {
    /// Encodes ``model`` alongside `Model.version.rawValue` in `Format`.
    ///
    /// - Parameter encoder: The encoder to write data to.
    /// - Throws: Any error thrown by `encoder` or by encoding ``model``.
    @inlinable
    public func encode(to encoder: any Encoder) throws {
        try Format.encode(model, to: encoder)
    }
}

extension VersionedPayload: Equatable where Model: Equatable {}

extension VersionedPayload: Hashable where Model: Hashable {}

extension VersionedPayload: Sendable where Model: Sendable {}
