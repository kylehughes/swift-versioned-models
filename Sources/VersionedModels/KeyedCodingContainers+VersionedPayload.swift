extension KeyedDecodingContainer {
    /// Decodes a ``VersionedPayload`` at `key` and returns its migrated model.
    ///
    /// - Parameters:
    ///   - type: The destination model type. Defaults to `Model.self` and may be omitted when inferred from context.
    ///   - format: The wire format of the payload. Defaults to ``VersionedPayloadFormats/Envelope``.
    ///   - key: The coding key the payload is stored under.
    /// - Returns: The decoded model, migrated to `Model`.
    /// - Throws: Any error thrown while decoding the ``VersionedPayload``.
    @inlinable
    public func decodeVersioned<Model, Format>(
        _ type: Model.Type = Model.self,
        format: Format.Type = VersionedPayloadFormats.Envelope.self,
        forKey key: Key
    ) throws -> Model where Model: DecodableVersionable, Format: VersionedPayloadFormat {
        try decode(VersionedPayload<Model, Format>.self, forKey: key).model
    }

    /// Decodes a ``VersionedPayload`` at `key`, if present, and returns its migrated model.
    ///
    /// - Parameters:
    ///   - type: The destination model type. Defaults to `Model.self` and may be omitted when inferred from context.
    ///   - format: The wire format of the payload. Defaults to ``VersionedPayloadFormats/Envelope``.
    ///   - key: The coding key the payload is stored under.
    /// - Returns: The decoded model, migrated to `Model`, or `nil` if the key is absent or `null`.
    /// - Throws: Any error thrown while decoding the ``VersionedPayload``.
    @inlinable
    public func decodeVersionedIfPresent<Model, Format>(
        _ type: Model.Type = Model.self,
        format: Format.Type = VersionedPayloadFormats.Envelope.self,
        forKey key: Key
    ) throws -> Model? where Model: DecodableVersionable, Format: VersionedPayloadFormat {
        try decodeIfPresent(VersionedPayload<Model, Format>.self, forKey: key)?.model
    }
}

extension KeyedEncodingContainer {
    /// Encodes `model` wrapped in a ``VersionedPayload`` at `key`.
    ///
    /// - Parameters:
    ///   - model: The model to encode.
    ///   - format: The wire format of the payload. Defaults to ``VersionedPayloadFormats/Envelope``.
    ///   - key: The coding key to store the payload under.
    /// - Throws: Any error thrown while encoding the ``VersionedPayload``.
    @inlinable
    public mutating func encodeVersioned<Model, Format>(
        _ model: Model,
        format: Format.Type = VersionedPayloadFormats.Envelope.self,
        forKey key: Key
    ) throws where Model: Encodable & Versionable, Format: VersionedPayloadFormat {
        try encode(VersionedPayload<Model, Format>(model), forKey: key)
    }

    /// Encodes `model` wrapped in a ``VersionedPayload`` at `key` if it is not `nil`.
    ///
    /// - Parameters:
    ///   - model: The model to encode, if any.
    ///   - format: The wire format of the payload. Defaults to ``VersionedPayloadFormats/Envelope``.
    ///   - key: The coding key to store the payload under.
    /// - Throws: Any error thrown while encoding the ``VersionedPayload``.
    @inlinable
    public mutating func encodeVersionedIfPresent<Model, Format>(
        _ model: Model?,
        format: Format.Type = VersionedPayloadFormats.Envelope.self,
        forKey key: Key
    ) throws where Model: Encodable & Versionable, Format: VersionedPayloadFormat {
        try encodeIfPresent(model.map(VersionedPayload<Model, Format>.init), forKey: key)
    }
}
