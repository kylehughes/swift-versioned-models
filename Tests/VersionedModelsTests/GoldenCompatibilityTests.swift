import Foundation
import Testing
import VersionedModels

@Suite("Golden File-Compatibility")
struct GoldenCompatibilityTests {
    @Test("Decodes CodeMonkeyApple Note v1 JSON fixture into NoteV3 and upgrades on re-encode")
    func decodesAndUpgradesMultiVersionFixture() throws {
        let v1JSON = Data(#"{"model":{"text":"hello"},"version":1}"#.utf8)

        let decoded = try JSONDecoder().decode(VersionedEnvelope<NoteV3>.self, from: v1JSON)

        #expect(decoded.version == .v3)

        #expect(
            decoded.model
                == NoteV3(
                    title: "Untitled",
                    body: "hello",
                    tags: [],
                    migrationLog: ["v1->v2", "v2->v3"]
                )
        )

        let reencoded = try JSONEncoder().encode(decoded)

        let object = try #require(
            try JSONSerialization.jsonObject(with: reencoded) as? [String: Any]
        )

        let modelObject = try #require(object["model"] as? [String: Any])

        #expect(Set(object.keys) == ["model", "version"])
        #expect((object["version"] as? NSNumber)?.uintValue == 3)
        #expect(modelObject["title"] as? String == "Untitled")
        #expect(modelObject["body"] as? String == "hello")
        #expect(modelObject["tags"] as? [String] == [])
    }

    @Test("Decodes CodeMonkeyApple TimeIntervalSelection v1 JSON fixture")
    func decodesTimeIntervalSelectionFixture() throws {
        let json = Data(#"{"model":{"builtIn":{"_0":300}},"version":1}"#.utf8)

        let envelope = try JSONDecoder().decode(VersionedEnvelope<TimeIntervalSelection>.self, from: json)

        #expect(envelope.model == .builtIn(300))
        #expect(envelope.version == .v1)
    }

    @Test("Encodes TimeIntervalSelection with exact top-level wire keys and direct model payload")
    func encodesTimeIntervalSelectionStructure() throws {
        let selection = TimeIntervalSelection.builtIn(300)
        let encoder = JSONEncoder()
        let encodedEnvelope = try encoder.encode(VersionedEnvelope(selection))
        let encodedModel = try encoder.encode(selection)

        let envelopeObject = try #require(
            try JSONSerialization.jsonObject(with: encodedEnvelope) as? [String: Any]
        )

        let directModelObject = try #require(
            try JSONSerialization.jsonObject(with: encodedModel) as? [String: Any]
        )

        #expect(Set(envelopeObject.keys) == ["model", "version"])
        #expect((envelopeObject["version"] as? NSNumber)?.uintValue == 1)

        #expect(
            NSDictionary(dictionary: try #require(envelopeObject["model"] as? [String: Any]))
                .isEqual(to: directModelObject)
        )
    }

    @Test("Handles reversed key order, unknown top-level keys, and snake_case key strategies")
    func keyOrderUnknownKeysAndSnakeCaseStrategies() throws {
        let modelFirst = Data(#"{"model":{"text":"first"},"version":1}"#.utf8)
        let versionFirst = Data(#"{"version":1,"model":{"text":"second"}}"#.utf8)
        let withExtras = Data(#"{"extra":"ignored","version":1,"nested":{"a":1},"model":{"text":"extra"}}"#.utf8)

        let decoder = JSONDecoder()
        #expect(try decoder.decode(VersionedEnvelope<NoteV1>.self, from: modelFirst).model.text == "first")
        #expect(try decoder.decode(VersionedEnvelope<NoteV1>.self, from: versionFirst).model.text == "second")
        #expect(try decoder.decode(VersionedEnvelope<NoteV1>.self, from: withExtras).model.text == "extra")

        let snakeEncoder = JSONEncoder()
        snakeEncoder.keyEncodingStrategy = .convertToSnakeCase
        let snakeDecoder = JSONDecoder()
        snakeDecoder.keyDecodingStrategy = .convertFromSnakeCase

        let snakeV1 = SnakeCaseModelV1(displayName: "Ada Lovelace")
        let encoded = try snakeEncoder.encode(VersionedEnvelope(snakeV1))

        let rawObject = try #require(
            try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )

        let rawModel = try #require(rawObject["model"] as? [String: Any])
        #expect(Set(rawObject.keys) == ["model", "version"])
        #expect(rawModel["display_name"] as? String == "Ada Lovelace")

        let decodedV2 = try snakeDecoder.decode(VersionedEnvelope<SnakeCaseModelV2>.self, from: encoded)
        #expect(decodedV2.version == .v2)
        #expect(decodedV2.model == SnakeCaseModelV2(fullDisplayName: "Ada Lovelace"))
    }

    @Test("Decodes literal XML property list fixture and round-trips XML and binary plists")
    func propertyListRoundTrips() throws {
        let xmlFixture = Data(
            """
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
            """
            .utf8
        )

        let migratedFromXML = try PropertyListDecoder().decode(VersionedEnvelope<NoteV3>.self, from: xmlFixture)
        #expect(migratedFromXML.version == .v3)
        #expect(migratedFromXML.model.title == "Untitled")
        #expect(migratedFromXML.model.body == "Buy groceries")
        #expect(migratedFromXML.model.migrationLog == ["v1->v2", "v2->v3"])

        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = format
            let decoder = PropertyListDecoder()

            let v1Data = try encoder.encode(VersionedEnvelope(NoteV1(text: "List item")))
            let decodedV1 = try decoder.decode(VersionedEnvelope<NoteV1>.self, from: v1Data)
            #expect(decodedV1.model == NoteV1(text: "List item"))
            #expect(decodedV1.version == .v1)

            let migratedV3 = try decoder.decode(VersionedEnvelope<NoteV3>.self, from: v1Data)
            #expect(migratedV3.version == .v3)
            #expect(migratedV3.model.body == "List item")
            #expect(migratedV3.model.migrationLog == ["v1->v2", "v2->v3"])

            let v3Data = try encoder.encode(migratedV3)
            let roundTrippedV3 = try decoder.decode(VersionedEnvelope<NoteV3>.self, from: v3Data)
            #expect(roundTrippedV3 == migratedV3)
        }
    }
}

private enum SnakeCaseVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

private struct SnakeCaseModelV1: Codable, Equatable, Sendable {
    let displayName: String
}

extension SnakeCaseModelV1: DecodableVersionable {
    static let version: SnakeCaseVersion = .v1
}

private struct SnakeCaseModelV2: Codable, Equatable, Sendable {
    let fullDisplayName: String
}

extension SnakeCaseModelV2: DecodableVersionable {
    static let version: SnakeCaseVersion = .v2

    init(migratingFrom previous: SnakeCaseModelV1) {
        fullDisplayName = previous.displayName
    }
}
