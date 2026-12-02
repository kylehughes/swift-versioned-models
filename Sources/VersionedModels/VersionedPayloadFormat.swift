/// A `Codable` wire shape that pairs a model with its schema version.
///
/// Conform to `VersionedPayloadFormat` to define a custom wire layout for ``VersionedPayload``.
/// Implementations read the raw `UInt` version number from wherever their format keeps it and delegate
/// version validation, historical decoding, and forward migration to one of the `decode(rawVersion:...)`
/// methods on ``DecodableVersionable``.
///
/// For simple keyed or flattened layouts that only customize key names, conform to
/// ``KeyedVersionedPayloadFormat`` or ``FlattenedVersionedPayloadFormat`` instead.
public protocol VersionedPayloadFormat: Sendable {
    /// Decodes a payload in this format and migrates its model forward to `Model`.
    ///
    /// - Parameters:
    ///   - type: The destination model type.
    ///   - decoder: The decoder to read the payload from.
    /// - Returns: A decoded and migrated instance of `Model`.
    /// - Throws: ``VersionedPayloadDecodingError`` for future or unknown versions, ``VersionMigrationError``
    ///   for unreachable versions or non-ascending inspected links, any `DecodingError`, or any error thrown
    ///   by a migration initializer.
    static func decode<Model>(_ type: Model.Type, from decoder: any Decoder) throws -> Model
    where Model: DecodableVersionable

    /// Encodes `model` alongside `Model.version.rawValue` in this format.
    ///
    /// - Parameters:
    ///   - model: The model to encode.
    ///   - encoder: The encoder to write the payload to.
    /// - Throws: Any error thrown by `encoder` or by encoding `model`.
    static func encode<Model>(_ model: Model, to encoder: any Encoder) throws
    where Model: Encodable & Versionable
}

/// A payload format that stores the raw version and encoded model under two keys of a single keyed container.
///
/// Conform by providing distinct ``versionKey`` and ``modelKey`` names; default `decode` and `encode`
/// implementations handle version validation, historical decoding, migration, and re-encoding automatically.
///
/// - Important: ``versionKey`` and ``modelKey`` must not be equal. When pairing a custom keyed format with
///   `.convertToSnakeCase` / `.convertFromSnakeCase`, supply camelCase key names (such as `"schemaVersion"`)
///   so both encoding and decoding map to the same wire keys.
public protocol KeyedVersionedPayloadFormat: VersionedPayloadFormat {
    /// The coding key that stores the encoded model.
    static var modelKey: String { get }

    /// The coding key that stores the raw unsigned integer version number.
    static var versionKey: String { get }
}

/// A payload format that stores the raw version key alongside the model's own keys in the same keyed container.
///
/// Conform by providing ``versionKey``; default `decode` and `encode` implementations handle reading and
/// stamping the version key around the model's own `Codable` representation.
///
/// - Important: Flattened formats require every model in the migration chain to encode and decode using a
///   keyed container (for example, standard structs or classes). Decoding a single-value or unkeyed model
///   throws `DecodingError.typeMismatch`, and encoding a single-value or unkeyed model is unsupported and
///   traps inside Foundation encoders. Avoid giving a model a coding key with the same name as ``versionKey``
///   (encoding writes the model first and then stamps ``versionKey``, overwriting any colliding key), note that
///   dynamic dictionary models (`[String: Value]`) see ``versionKey`` as an entry during decode, and supply a
///   camelCase key name when pairing with `.convertToSnakeCase` / `.convertFromSnakeCase`.
public protocol FlattenedVersionedPayloadFormat: VersionedPayloadFormat {
    /// The coding key that stores the raw unsigned integer version number alongside the model's keys.
    static var versionKey: String { get }
}

@usableFromInline
struct _VersionedPayloadCodingKey: CodingKey {
    @usableFromInline let stringValue: String

    @inlinable
    init(_ stringValue: String) {
        self.stringValue = stringValue
    }

    @inlinable
    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    @inlinable
    init?(intValue: Int) {
        nil
    }

    @inlinable var intValue: Int? {
        nil
    }
}

extension KeyedVersionedPayloadFormat {
    /// Decodes the raw version from ``versionKey``, validates it, then decodes and migrates the model from ``modelKey``.
    ///
    /// - Parameters:
    ///   - type: The destination model type.
    ///   - decoder: The decoder to read the payload from.
    /// - Returns: A decoded and migrated instance of `Model`.
    /// - Throws: ``VersionedPayloadDecodingError``, ``VersionMigrationError``, any `DecodingError`, or any
    ///   error thrown by a migration initializer.
    @inlinable
    public static func decode<Model>(_ type: Model.Type, from decoder: any Decoder) throws -> Model
    where Model: DecodableVersionable {
        precondition(versionKey != modelKey, "KeyedVersionedPayloadFormat.versionKey and modelKey must be distinct.")

        let container = try decoder.container(keyedBy: _VersionedPayloadCodingKey.self)
        let rawVersion = try container.decode(UInt.self, forKey: _VersionedPayloadCodingKey(versionKey))

        var source = _VersionedModelSource(storage: .named(container, _VersionedPayloadCodingKey(modelKey)))

        return try Model._decode(rawVersion: rawVersion, from: &source)
    }

    /// Encodes `model` under ``modelKey`` and `Model.version.rawValue` under ``versionKey``.
    ///
    /// - Parameters:
    ///   - model: The model to encode.
    ///   - encoder: The encoder to write the payload to.
    /// - Throws: Any error thrown by `encoder` or by encoding `model`.
    @inlinable
    public static func encode<Model>(_ model: Model, to encoder: any Encoder) throws
    where Model: Encodable & Versionable {
        precondition(versionKey != modelKey, "KeyedVersionedPayloadFormat.versionKey and modelKey must be distinct.")

        var container = encoder.container(keyedBy: _VersionedPayloadCodingKey.self)
        try container.encode(model, forKey: _VersionedPayloadCodingKey(modelKey))
        try container.encode(Model.version.rawValue, forKey: _VersionedPayloadCodingKey(versionKey))
    }
}

extension FlattenedVersionedPayloadFormat {
    /// Decodes the raw version from ``versionKey``, validates it, then decodes and migrates the model from `decoder`.
    ///
    /// - Parameters:
    ///   - type: The destination model type.
    ///   - decoder: The decoder to read the payload from.
    /// - Returns: A decoded and migrated instance of `Model`.
    /// - Throws: ``VersionedPayloadDecodingError``, ``VersionMigrationError``, any `DecodingError`, or any
    ///   error thrown by a migration initializer.
    @inlinable
    public static func decode<Model>(_ type: Model.Type, from decoder: any Decoder) throws -> Model
    where Model: DecodableVersionable {
        let container = try decoder.container(keyedBy: _VersionedPayloadCodingKey.self)
        let rawVersion = try container.decode(UInt.self, forKey: _VersionedPayloadCodingKey(versionKey))

        return try Model.decode(rawVersion: rawVersion, from: decoder)
    }

    /// Encodes the model's own keyed representation and then stamps `Model.version.rawValue` under ``versionKey``.
    ///
    /// - Parameters:
    ///   - model: The model to encode.
    ///   - encoder: The encoder to write the payload to.
    /// - Throws: Any error thrown by `encoder` or by encoding `model`.
    @inlinable
    public static func encode<Model>(_ model: Model, to encoder: any Encoder) throws
    where Model: Encodable & Versionable {
        try model.encode(to: encoder)

        var container = encoder.container(keyedBy: _VersionedPayloadCodingKey.self)
        try container.encode(Model.version.rawValue, forKey: _VersionedPayloadCodingKey(versionKey))
    }
}
