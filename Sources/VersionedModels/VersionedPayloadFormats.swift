/// The built-in ``VersionedPayloadFormat`` implementations provided by `VersionedModels`.
public enum VersionedPayloadFormats {
    /// The default wire format: a keyed container with `"version"` and `"model"`.
    ///
    /// On the wire, `Envelope` pairs `"version"` (the raw `UInt` of `Model.version`) with `"model"`
    /// (the concrete model encoded directly without an intermediate wrapper).
    public enum Envelope: VersionedPayloadFormat {
        /// The keyed container keys used for encoding and decoding a ``VersionedEnvelope``.
        public enum CodingKeys: String, CodingKey, Sendable {
            /// The key storing the concrete model payload directly.
            case model = "model"

            /// The key storing the raw unsigned integer schema version.
            case version = "version"
        }

        /// Decodes `"version"` as a raw `UInt`, validates it, then decodes and migrates `"model"`.
        ///
        /// - Parameters:
        ///   - type: The destination model type.
        ///   - decoder: The decoder to read the payload from.
        /// - Returns: A decoded and migrated instance of `Model`.
        /// - Throws: ``VersionedPayloadDecodingError`` for future or unknown versions, ``VersionMigrationError``
        ///   for unreachable versions or non-ascending inspected links, any `DecodingError` from a missing or
        ///   malformed `"version"` or `"model"` value, or any error thrown by a migration initializer.
        @inlinable
        public static func decode<Model>(_ type: Model.Type, from decoder: any Decoder) throws -> Model
        where Model: DecodableVersionable {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let rawVersion = try container.decode(UInt.self, forKey: .version)

            var source = _VersionedModelSource(storage: .envelope(container))

            return try Model._decode(rawVersion: rawVersion, from: &source)
        }

        /// Encodes `model` directly under `"model"` and `Model.version.rawValue` under `"version"`.
        ///
        /// - Parameters:
        ///   - model: The model to encode.
        ///   - encoder: The encoder to write the payload to.
        /// - Throws: Any error thrown by `encoder` or by encoding `model`.
        @inlinable
        public static func encode<Model>(_ model: Model, to encoder: any Encoder) throws
        where Model: Encodable & Versionable {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(model, forKey: .model)
            try container.encode(Model.version.rawValue, forKey: .version)
        }
    }

    /// A flattened wire format that stores `"version"` alongside the model's own keys.
    ///
    /// See ``FlattenedVersionedPayloadFormat`` for the keyed-container preconditions of flattened payloads.
    public enum Flattened: FlattenedVersionedPayloadFormat {
        /// The coding key storing the raw unsigned integer schema version (`"version"`).
        public static let versionKey = "version"
    }

    /// A positional wire format that stores the raw version number followed by the model in an unkeyed container.
    ///
    /// On the wire in JSON, this encodes as `[version, model]`.
    public enum Unkeyed: VersionedPayloadFormat {
        /// Decodes the raw version number, validates it, then decodes and migrates the next element.
        ///
        /// - Parameters:
        ///   - type: The destination model type.
        ///   - decoder: The decoder to read the payload from.
        /// - Returns: A decoded and migrated instance of `Model`.
        /// - Throws: ``VersionedPayloadDecodingError`` for future or unknown versions, ``VersionMigrationError``
        ///   for unreachable versions or non-ascending inspected links, any `DecodingError`, or any error thrown
        ///   by a migration initializer.
        @inlinable
        public static func decode<Model>(_ type: Model.Type, from decoder: any Decoder) throws -> Model
        where Model: DecodableVersionable {
            var container = try decoder.unkeyedContainer()
            let rawVersion = try container.decode(UInt.self)

            return try Model.decode(rawVersion: rawVersion, from: &container)
        }

        /// Encodes `Model.version.rawValue` followed by `model` into an unkeyed container.
        ///
        /// - Parameters:
        ///   - model: The model to encode.
        ///   - encoder: The encoder to write the payload to.
        /// - Throws: Any error thrown by `encoder` or by encoding `model`.
        @inlinable
        public static func encode<Model>(_ model: Model, to encoder: any Encoder) throws
        where Model: Encodable & Versionable {
            var container = encoder.unkeyedContainer()
            try container.encode(Model.version.rawValue)
            try container.encode(model)
        }
    }
}
