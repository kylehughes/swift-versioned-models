import Foundation
import Testing
import VersionedModels

@Suite("Payload Formats and Ergonomics")
struct PayloadFormatTests {
    let decoder = JSONDecoder()
    let encoder = JSONEncoder()

    @Test("Preserves default VersionedEnvelope call sites, CodingKeys, zero-overhead layout, and debugDescription")
    func defaultEnvelopeCallSitesAndLayout() throws {
        let note = NoteV3(title: "T", body: "B", tags: ["tag"])
        let envelope = VersionedEnvelope(note)
        let explicit: VersionedEnvelope<NoteV3> = envelope
        let viaPayload: VersionedPayload<NoteV3, VersionedPayloadFormats.Envelope> = explicit
        let decoded = try decoder.decode(VersionedEnvelope<NoteV3>.self, from: encoder.encode(viaPayload))

        var mutableEnvelope = VersionedEnvelope(note)
        mutableEnvelope.model = NoteV3(title: "Updated", body: "B", tags: ["edited"])
        #expect(mutableEnvelope.model.title == "Updated")
        #expect(mutableEnvelope.version == .v3)
        #expect(decoded == envelope)
        #expect(VersionedEnvelope<NoteV3>.CodingKeys.version.stringValue == "version")
        #expect(VersionedEnvelope<NoteV3>.CodingKeys.model.stringValue == "model")
        #expect(MemoryLayout<VersionedEnvelope<NoteV3>>.size == MemoryLayout<NoteV3>.size)
        #expect(MemoryLayout<FlattenedVersionedPayload<NoteV3>>.size == MemoryLayout<NoteV3>.size)
        #expect(MemoryLayout<UnkeyedVersionedPayload<NoteV3>>.size == MemoryLayout<NoteV3>.size)
        #expect(String(reflecting: envelope).hasPrefix("VersionedPayload(version: "))
        #expect(String(reflecting: envelope).contains("v3"))
    }

    @Test("Supports FlattenedVersionedPayload in JSON and XML/binary PropertyLists, including preconditions")
    func flattenedFormatAndPreconditions() throws {
        let v1JSON = Data(#"{"version": 1, "text": "Buy groceries"}"#.utf8)
        let decoded = try decoder.decode(FlattenedVersionedPayload<NoteV3>.self, from: v1JSON)

        #expect(decoded.version == .v3)
        #expect(decoded.model.body == "Buy groceries")
        #expect(decoded.model.migrationLog == ["v1->v2", "v2->v3"])

        let encoded = try encoder.encode(decoded)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect((object["version"] as? NSNumber)?.uintValue == 3)
        #expect(object["body"] as? String == "Buy groceries")
        #expect(object["model"] == nil)

        let roundTripped = try decoder.decode(FlattenedVersionedPayload<NoteV3>.self, from: encoded)
        #expect(roundTripped.model.body == "Buy groceries")

        #expect(
            throws: VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source: 99, destination: 3)
        ) {
            try decoder.decode(FlattenedVersionedPayload<NoteV3>.self, from: Data(#"{"version": 99}"#.utf8))
        }

        #expect(throws: VersionedPayloadDecodingError.versionUnknown(0)) {
            try decoder.decode(FlattenedVersionedPayload<NoteV3>.self, from: Data(#"{"version": 0}"#.utf8))
        }

        // XML and binary property list round-trips.
        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            let plistEncoder = PropertyListEncoder()
            plistEncoder.outputFormat = format
            let plistData = try plistEncoder.encode(FlattenedVersionedPayload(NoteV1(text: "plist")))
            let fromPlist = try PropertyListDecoder().decode(FlattenedVersionedPayload<NoteV3>.self, from: plistData)
            #expect(fromPlist.model.body == "plist")
            #expect(fromPlist.model.migrationLog == ["v1->v2", "v2->v3"])
        }

        // Precondition: decoding a single-value model under a flattened format throws DecodingError.typeMismatch.
        do {
            _ = try decoder.decode(
                FlattenedVersionedPayload<SingleValueModelV1>.self,
                from: Data(#"{"version": 1}"#.utf8)
            )
            Issue.record("Expected DecodingError.typeMismatch")
        } catch DecodingError.typeMismatch {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        // Precondition: encoding stamps versionKey after model.encode(to:), overwriting a colliding "version" key.
        let colliding = CollidingVersionKeyModel(version: "model-value", label: "kept")
        let collidingEncoded = try encoder.encode(FlattenedVersionedPayload(colliding))
        let collidingObject = try #require(try JSONSerialization.jsonObject(with: collidingEncoded) as? [String: Any])
        #expect((collidingObject["version"] as? NSNumber)?.uintValue == 1)
        #expect(collidingObject["label"] as? String == "kept")
    }

    @Test("Supports KeyedVersionedPayloadFormat and FlattenedVersionedPayloadFormat customization protocols")
    func keyedAndFlattenedCustomizationProtocols() throws {
        let keyedV1 = Data(#"{"schemaVersion": 1, "payload": {"text": "hello"}}"#.utf8)
        let decodedKeyed = try decoder.decode(VersionedPayload<NoteV3, SchemaKeyedFormat>.self, from: keyedV1)

        #expect(decodedKeyed.model.body == "hello")
        #expect(decodedKeyed.version == .v3)

        let keyedObject = try #require(
            try JSONSerialization.jsonObject(with: encoder.encode(decodedKeyed)) as? [String: Any]
        )
        #expect(Set(keyedObject.keys) == ["schemaVersion", "payload"])
        #expect((keyedObject["schemaVersion"] as? NSNumber)?.uintValue == 3)

        let inferredKeyed = VersionedPayload(NoteV1(text: "x"), format: SchemaKeyedFormat.self)
        let reencodedKeyed = try encoder.encode(inferredKeyed)
        #expect(
            try decoder.decode(VersionedPayload<NoteV1, SchemaKeyedFormat>.self, from: reencodedKeyed) == inferredKeyed
        )

        let flattenedV1 = Data(#"{"schemaVersion": 1, "text": "flat-custom"}"#.utf8)
        let decodedFlat = try decoder.decode(VersionedPayload<NoteV3, SchemaFlattenedFormat>.self, from: flattenedV1)
        #expect(decodedFlat.model.body == "flat-custom")

        let flatObject = try #require(
            try JSONSerialization.jsonObject(with: encoder.encode(decodedFlat)) as? [String: Any]
        )
        #expect((flatObject["schemaVersion"] as? NSNumber)?.uintValue == 3)
        #expect(flatObject["body"] as? String == "flat-custom")
        #expect(flatObject["version"] == nil)
    }

    @Test("Supports UnkeyedVersionedPayload in JSON and PropertyLists and advances unkeyed container cursor")
    func unkeyedFormatAndCursorAdvancement() throws {
        let v1JSON = Data(#"[1, {"text": "positional"}]"#.utf8)
        let decoded = try decoder.decode(UnkeyedVersionedPayload<NoteV3>.self, from: v1JSON)

        #expect(decoded.model.body == "positional")
        #expect(decoded.model.migrationLog == ["v1->v2", "v2->v3"])

        let array = try #require(try JSONSerialization.jsonObject(with: encoder.encode(decoded)) as? [Any])
        #expect(array.count == 2)
        #expect((array[0] as? NSNumber)?.uintValue == 3)

        #expect(
            throws: VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source: 9, destination: 3)
        ) {
            try decoder.decode(UnkeyedVersionedPayload<NoteV3>.self, from: Data(#"[9, "not a model"]"#.utf8))
        }

        #expect(throws: VersionedPayloadDecodingError.versionUnknown(0)) {
            try decoder.decode(UnkeyedVersionedPayload<NoteV3>.self, from: Data(#"[0, "not a model"]"#.utf8))
        }

        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            let plistEncoder = PropertyListEncoder()
            plistEncoder.outputFormat = format
            let plistData = try plistEncoder.encode(UnkeyedVersionedPayload(NoteV1(text: "plist")))
            let fromPlist = try PropertyListDecoder().decode(UnkeyedVersionedPayload<NoteV3>.self, from: plistData)
            #expect(fromPlist.model.body == "plist")
        }

        // Verify inout UnkeyedDecodingContainer cursor advances past the model to a trailing element,
        // both for existential `any UnkeyedDecodingContainer` and typed generic `C: UnkeyedDecodingContainer`.
        let streamJSON = Data(#"[1, {"text": "streamed"}, "trailing-marker"]"#.utf8)
        let streamed = try decoder.decode(UnkeyedWithTrailingProbe.self, from: streamJSON)
        #expect(streamed.note.body == "streamed")
        #expect(streamed.trailing == "trailing-marker")

        var genericContainer = SingleElementUnkeyedContainer(payload: Data(#"{"text": "generic-unkeyed"}"#.utf8))
        let genericDecoded = try decodeFromGenericUnkeyed(rawVersion: 1, container: &genericContainer)
        #expect(genericDecoded.body == "generic-unkeyed")
        #expect(genericContainer.currentIndex == 1)
    }

    @Test("Supports fully custom formats: nested metadata, string tags, and Base64 blobs via VersionedModelDecoder")
    func fullyCustomFormatsAndModelDecoder() throws {
        // 1. Nested metadata object.
        let nested = Data(#"{"meta": {"v": 2}, "data": {"title": "T", "body": "B"}}"#.utf8)
        let fromNested = try decoder.decode(VersionedPayload<NoteV3, MetaFormat>.self, from: nested)
        #expect(fromNested.model.migrationLog == ["v2->v3"])
        let nestedAgain = try encoder.encode(fromNested)
        #expect(try decoder.decode(VersionedPayload<NoteV3, MetaFormat>.self, from: nestedAgain) == fromNested)

        // 2. String version tag ("v1").
        let tagged = Data(#"{"schema": "v1", "note": {"text": "tagged"}}"#.utf8)
        let fromTagged = try decoder.decode(VersionedPayload<NoteV3, TagFormat>.self, from: tagged)
        #expect(fromTagged.model.body == "tagged")

        #expect(throws: VersionedPayloadDecodingError.versionUnknown(0)) {
            try decoder.decode(
                VersionedPayload<NoteV3, TagFormat>.self,
                from: Data(#"{"schema": "v0", "note": {}}"#.utf8)
            )
        }

        #expect(throws: VersionMigrationError<NoteVersion>.ineligibleForMigration(source: .v1, destination: .v3)) {
            try decoder.decode(
                VersionedPayload<RootlessNoteV3, MetaFormat>.self,
                from: Data(#"{"meta": {"v": 1}, "data": {}}"#.utf8)
            )
        }

        // 3. Base64 JSON blob using VersionedModelDecoder + validateVersion(rawValue:) fast-fail.
        let base64Encoded = try encoder.encode(
            VersionedPayload(NoteV1(text: "secret-blob"), format: Base64BlobFormat.self)
        )
        let fromBase64 = try decoder.decode(VersionedPayload<NoteV3, Base64BlobFormat>.self, from: base64Encoded)
        #expect(fromBase64.model.body == "secret-blob")
        #expect(fromBase64.model.migrationLog == ["v1->v2", "v2->v3"])

        // Future version rejects via validateVersion(rawValue:) BEFORE Base64-decoding a corrupt blob string.
        let corruptFutureBlob = Data(#"{"version": 99, "blob": "!!!not-valid-base64!!!"}"#.utf8)
        #expect(
            throws: VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source: 99, destination: 3)
        ) {
            try decoder.decode(VersionedPayload<NoteV3, Base64BlobFormat>.self, from: corruptFutureBlob)
        }

        // Verify non-mutating VersionedModelDecoder overload works with a `let` decoder without `&`.
        let statelessDecoder = TrackingJSONModelDecoder(data: Data(#"{"text": "stateless"}"#.utf8))
        let fromStateless = try NoteV3.decode(rawVersion: 1, using: statelessDecoder)
        #expect(fromStateless.body == "stateless")

        // Verify inout VersionedModelDecoder mutating state is written back on both success and throw paths.
        var trackingDecoder = TrackingJSONModelDecoder(data: Data(#"{"text": "tracked"}"#.utf8))
        let tracked = try NoteV3.decode(rawVersion: 1, using: &trackingDecoder)
        #expect(tracked.body == "tracked")
        #expect(trackingDecoder.decodeCount == 1)

        var throwingDecoder = TrackingJSONModelDecoder(data: Data(#"{"wrong": true}"#.utf8))
        #expect(throws: DecodingError.self) {
            try NoteV3.decode(rawVersion: 1, using: &throwingDecoder)
        }
        #expect(throwingDecoder.decodeCount == 1)
    }

    @Test("Supports Keyed*Container versioned helpers with default and explicit formats")
    func keyedContainerVersionedHelpers() throws {
        let json = Data(
            """
            {
                "createdBy": "kyle",
                "schemaVersion": 1,
                "note": {"text": "bespoke"},
                "requiredDefault": {"version": 1, "model": {"text": "req-default"}},
                "requiredCustom": [2, {"title": "Req", "body": "req-unkeyed"}],
                "pinned": {"version": 2, "model": {"title": "P", "body": "pinned"}},
                "draft": {"version": 1, "text": "draft"},
                "nullField": null
            }
            """
            .utf8
        )

        let document = try decoder.decode(Document.self, from: json)
        #expect(document.createdBy == "kyle")
        #expect(document.note.body == "bespoke")
        #expect(document.requiredDefault.body == "req-default")
        #expect(document.requiredCustom.body == "req-unkeyed")
        #expect(document.pinned?.body == "pinned")
        #expect(document.draft?.body == "draft")
        #expect(document.archived == nil)
        #expect(document.nullField == nil)

        let reencodedData = try encoder.encode(document)
        let reencoded = try decoder.decode(Document.self, from: reencodedData)
        #expect(reencoded.note == document.note)
        #expect(reencoded.requiredDefault == document.requiredDefault)
        #expect(reencoded.requiredCustom == document.requiredCustom)
        #expect(reencoded.pinned == document.pinned)
        #expect(reencoded.draft == document.draft)
        #expect(reencoded.archived == nil)
        #expect(reencoded.nullField == nil)
    }

    @Test("Supports fluent migration APIs, ModelVersion.earliest/latest, and typed validateVersion")
    func fluentAPIsEarliestLatestAndValidateVersion() throws {
        let v1 = NoteV1(text: "fluent")
        let v2 = NoteV2(title: "T", body: "B")
        let v3 = NoteV3(title: "", body: "", tags: [])
        let family: [any Versionable<NoteVersion>] = [v1, v2]

        #expect(try v1.migrated(to: NoteV3.self) == NoteV3.migrate(from: v1))
        #expect(try family.map { try $0.migrated(to: NoteV3.self) }.count == 2)
        #expect(v1.canMigrate(to: NoteV3.self))
        #expect(!v3.canMigrate(to: NoteV1.self))

        let inferred: NoteV3 = try v1.migrated()
        #expect(inferred.body == "fluent")

        // canMigrate(fromVersion:) vs canMigrate(from:) distinction on AlternateNoteV1.
        #expect(NoteV3.canMigrate(fromVersion: .v1))
        #expect(NoteV3.canMigrate(fromVersion: .v2))
        #expect(NoteV3.canMigrate(fromVersion: .v3))
        #expect(!NoteV1.canMigrate(fromVersion: .v3))
        #expect(!RootlessNoteV3.canMigrate(fromVersion: .v1))
        #expect(!NoteV3.canMigrate(from: UnlinkedAlternateNoteV1()))

        // VersionedPayload.migrated(to:) preserves format.
        let flattenedV1 = FlattenedVersionedPayload(v1)
        let flattenedV3: FlattenedVersionedPayload<NoteV3> = try flattenedV1.migrated()
        #expect(flattenedV3.version == .v3)
        #expect(flattenedV3.model.body == "fluent")
        #expect(try VersionedEnvelope(v1).migrated(to: NoteV3.self).model.body == "fluent")

        // ModelVersion.earliest / latest across normal, reversed-declaration, and empty enums.
        #expect(NoteVersion.earliest == .v1)
        #expect(NoteVersion.latest == .v3)
        #expect(UnorderedDeclarationVersion.earliest == .v2)
        #expect(UnorderedDeclarationVersion.latest == .v10)
        #expect(EmptyVersion.earliest == nil)
        #expect(EmptyVersion.latest == nil)

        // validateVersion(rawValue:) typed throws.
        #expect(try NoteV3.validateVersion(rawValue: 1) == .v1)
        #expect(try NoteV3.validateVersion(rawValue: 3) == .v3)

        do {
            _ = try NoteV3.validateVersion(rawValue: 99)
            Issue.record("Expected sourceHasHigherVersionThanDestination")
        } catch {
            let typed: VersionedPayloadDecodingError = error
            #expect(typed == .sourceHasHigherVersionThanDestination(source: 99, destination: 3))
        }

        do {
            _ = try NoteV3.validateVersion(rawValue: 0)
            Issue.record("Expected versionUnknown")
        } catch {
            let typed: VersionedPayloadDecodingError = error
            #expect(typed == .versionUnknown(0))
        }
    }
}

private enum SchemaKeyedFormat: KeyedVersionedPayloadFormat {
    static let modelKey = "payload"
    static let versionKey = "schemaVersion"
}

private enum SchemaFlattenedFormat: FlattenedVersionedPayloadFormat {
    static let versionKey = "schemaVersion"
}

private enum MetaFormat: VersionedPayloadFormat {
    enum CodingKeys: String, CodingKey {
        case data
        case meta
    }

    enum MetaKeys: String, CodingKey {
        case v
    }

    static func decode<Model>(_ type: Model.Type, from decoder: any Decoder) throws -> Model
    where Model: DecodableVersionable {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let meta = try container.nestedContainer(keyedBy: MetaKeys.self, forKey: .meta)

        return try Model.decode(rawVersion: meta.decode(UInt.self, forKey: .v), from: container, forKey: .data)
    }

    static func encode<Model>(_ model: Model, to encoder: any Encoder) throws
    where Model: Encodable & Versionable {
        var container = encoder.container(keyedBy: CodingKeys.self)
        var meta = container.nestedContainer(keyedBy: MetaKeys.self, forKey: .meta)
        try meta.encode(Model.version.rawValue, forKey: .v)
        try container.encode(model, forKey: .data)
    }
}

private enum TagFormat: VersionedPayloadFormat {
    enum CodingKeys: String, CodingKey {
        case note
        case schema
    }

    static func decode<Model>(_ type: Model.Type, from decoder: any Decoder) throws -> Model
    where Model: DecodableVersionable {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let tag = try container.decode(String.self, forKey: .schema)

        guard tag.hasPrefix("v"), let rawVersion = UInt(tag.dropFirst()) else {
            throw DecodingError.dataCorruptedError(forKey: .schema, in: container, debugDescription: "Bad tag")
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

private enum Base64BlobFormat: VersionedPayloadFormat {
    enum CodingKeys: String, CodingKey {
        case blob
        case version
    }

    static func decode<Model>(_ type: Model.Type, from decoder: any Decoder) throws -> Model
    where Model: DecodableVersionable {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawVersion = try container.decode(UInt.self, forKey: .version)

        // Validate version before spending work decoding Base64.
        _ = try Model.validateVersion(rawValue: rawVersion)

        let base64 = try container.decode(String.self, forKey: .blob)

        guard let data = Data(base64Encoded: base64) else {
            throw DecodingError.dataCorruptedError(forKey: .blob, in: container, debugDescription: "Invalid Base64")
        }

        var blobDecoder = TrackingJSONModelDecoder(data: data)

        return try Model.decode(rawVersion: rawVersion, using: &blobDecoder)
    }

    static func encode<Model>(_ model: Model, to encoder: any Encoder) throws
    where Model: Encodable & Versionable {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let data = try JSONEncoder().encode(model)
        try container.encode(Model.version.rawValue, forKey: .version)
        try container.encode(data.base64EncodedString(), forKey: .blob)
    }
}

private struct TrackingJSONModelDecoder: VersionedModelDecoder {
    let data: Data
    var decodeCount = 0

    mutating func decode<Model>(_ type: Model.Type) throws -> Model where Model: Decodable {
        decodeCount += 1

        return try JSONDecoder().decode(type, from: data)
    }
}

private struct UnkeyedWithTrailingProbe: Decodable {
    let note: NoteV3
    let trailing: String

    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        let rawVersion = try container.decode(UInt.self)
        note = try NoteV3.decode(rawVersion: rawVersion, from: &container)
        trailing = try container.decode(String.self)
    }
}

private func decodeFromGenericUnkeyed<Container>(
    rawVersion: UInt,
    container: inout Container
) throws -> NoteV3 where Container: UnkeyedDecodingContainer {
    try NoteV3.decode(rawVersion: rawVersion, from: &container)
}

private struct SingleElementUnkeyedContainer: UnkeyedDecodingContainer {
    let payload: Data
    var codingPath: [any CodingKey] = []
    var count: Int? = 1
    var currentIndex = 0

    var isAtEnd: Bool {
        currentIndex >= 1
    }

    mutating func decodeNil() throws -> Bool { false }

    mutating func decode<T>(_ type: T.Type) throws -> T where T: Decodable {
        currentIndex += 1
        return try JSONDecoder().decode(type, from: payload)
    }

    mutating func nestedContainer<NestedKey>(
        keyedBy type: NestedKey.Type
    ) throws -> KeyedDecodingContainer<NestedKey> where NestedKey: CodingKey {
        fatalError("Unused")
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        fatalError("Unused")
    }

    mutating func superDecoder() throws -> any Decoder {
        fatalError("Unused")
    }
}

private struct RootlessNoteV3: Codable, Equatable {}

extension RootlessNoteV3: DecodableVersionable {
    static let version: NoteVersion = .v3
}

private struct UnlinkedAlternateNoteV1 {}

extension UnlinkedAlternateNoteV1: Versionable {
    static let version: NoteVersion = .v1
}

private enum SingleValueVersion: UInt, ModelVersion {
    case v1 = 1
}

private struct SingleValueModelV1: RawRepresentable, Codable, Equatable {
    let rawValue: Int
}

extension SingleValueModelV1: DecodableVersionable {
    static let version: SingleValueVersion = .v1
}

private struct CollidingVersionKeyModel: Codable, Equatable {
    let version: String
    let label: String
}

extension CollidingVersionKeyModel: DecodableVersionable {
    static let version: SingleValueVersion = .v1
}

private enum UnorderedDeclarationVersion: UInt, ModelVersion {
    case v10 = 10
    case v2 = 2
    case v5 = 5
}

private struct EmptyVersion: ModelVersion {
    static let allCases: [Self] = []

    let rawValue: UInt
}

private struct Document: Codable {
    let createdBy: String
    let note: NoteV3
    let requiredDefault: NoteV3
    let requiredCustom: NoteV3
    let pinned: NoteV3?
    let draft: NoteV3?
    let archived: NoteV3?
    let nullField: NoteV3?

    enum CodingKeys: String, CodingKey {
        case archived
        case createdBy
        case draft
        case note
        case nullField
        case pinned
        case requiredCustom
        case requiredDefault
        case schemaVersion
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        createdBy = try container.decode(String.self, forKey: .createdBy)

        let rawVersion = try container.decode(UInt.self, forKey: .schemaVersion)
        note = try NoteV3.decode(rawVersion: rawVersion, from: container, forKey: .note)

        requiredDefault = try container.decodeVersioned(forKey: .requiredDefault)
        requiredCustom = try container.decodeVersioned(
            format: VersionedPayloadFormats.Unkeyed.self,
            forKey: .requiredCustom
        )
        pinned = try container.decodeVersionedIfPresent(forKey: .pinned)
        draft = try container.decodeVersionedIfPresent(
            format: VersionedPayloadFormats.Flattened.self,
            forKey: .draft
        )
        archived = try container.decodeVersionedIfPresent(forKey: .archived)
        nullField = try container.decodeVersionedIfPresent(forKey: .nullField)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(createdBy, forKey: .createdBy)
        try container.encode(NoteV3.version.rawValue, forKey: .schemaVersion)
        try container.encode(note, forKey: .note)
        try container.encodeVersioned(requiredDefault, forKey: .requiredDefault)
        try container.encodeVersioned(
            requiredCustom,
            format: VersionedPayloadFormats.Unkeyed.self,
            forKey: .requiredCustom
        )
        try container.encodeVersionedIfPresent(pinned, forKey: .pinned)
        try container.encodeVersionedIfPresent(
            draft,
            format: VersionedPayloadFormats.Flattened.self,
            forKey: .draft
        )
        try container.encodeVersionedIfPresent(archived, forKey: .archived)
        try container.encodeVersionedIfPresent(nullField, forKey: .nullField)
    }
}
