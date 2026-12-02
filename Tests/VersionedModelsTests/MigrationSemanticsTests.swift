import Foundation
import Testing
import VersionedModels

@Suite("Migration Semantics")
struct MigrationSemanticsTests {
    @Test("Supports decode-only historical models migrating into CodableVersionable destination")
    func decodeOnlyHistoricalModel() throws {
        let v1JSON = Data(#"{"version":1,"model":{"legacyName":"Old"}}"#.utf8)
        let decoded = try JSONDecoder().decode(VersionedEnvelope<CodableLatestV2>.self, from: v1JSON)

        #expect(decoded.version == .v2)
        #expect(decoded.model == CodableLatestV2(name: "Old"))

        let reencoded = try JSONEncoder().encode(decoded)
        let roundTripped = try JSONDecoder().decode(VersionedEnvelope<CodableLatestV2>.self, from: reencoded)
        #expect(roundTripped == decoded)
    }

    @Test("Rejects higher or unreachable versions when calling DecodableVersionable.decode directly")
    func directDecodeRejections() throws {
        let v1Data = Data(#"{"version":1,"model":{"text":"hello"}}"#.utf8)

        #expect(
            throws: VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source: 2, destination: 1)
        ) {
            try JSONDecoder().decode(DirectDecodeProbe<NoteV1>.self, from: v1Data)
        }

        #expect(
            throws: VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source: 3, destination: 2)
        ) {
            try JSONDecoder().decode(DirectDecodeHigherProbe<NoteV2>.self, from: v1Data)
        }
    }

    @Test("Migrates format-agnostic non-Codable models in memory")
    func formatAgnosticNonCodableMigration() throws {
        let v1 = ActionV1 {
            42
        }

        let v2 = try ActionV2.migrate(from: v1)

        #expect(v2.run() == "value=42")
        #expect(v1.modelVersion == .v1)
        #expect(v2.modelVersion == .v2)
        try ActionV2.validateMigrationChain()
        #expect(try ActionV2.reachableVersions() == [.v1, .v2])
    }

    @Test("Supports non-contiguous gapped versions and zero-based versions")
    func gappedAndZeroBasedVersions() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let gappedData = try encoder.encode(VersionedEnvelope(GappedV1(value: 5)))
        let migratedGapped = try decoder.decode(VersionedEnvelope<GappedV3>.self, from: gappedData)
        #expect(migratedGapped.version == .v3)
        #expect(migratedGapped.model == GappedV3(value: 25))
        try GappedV3.validateMigrationChain()

        let zeroData = try encoder.encode(VersionedEnvelope(ZeroBasedV0(label: "start")))
        let migratedZero = try decoder.decode(VersionedEnvelope<ZeroBasedV1>.self, from: zeroData)
        #expect(migratedZero.version == .v1)
        #expect(migratedZero.model == ZeroBasedV1(label: "start:v1"))
        try ZeroBasedV1.validateMigrationChain()
    }

    @Test("Executes multi-hop, partial-hop, and same-version decoding accurately")
    func hopExecutionOrderAndSameVersionNoOp() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let v1Data = try encoder.encode(VersionedEnvelope(NoteV1(text: "Body")))
        let fromV1 = try decoder.decode(VersionedEnvelope<NoteV3>.self, from: v1Data)
        #expect(fromV1.model.migrationLog == ["v1->v2", "v2->v3"])
        #expect(fromV1.version == .v3)

        let v2Data = try encoder.encode(VersionedEnvelope(NoteV2(title: "Draft", body: "Body")))
        let fromV2 = try decoder.decode(VersionedEnvelope<NoteV3>.self, from: v2Data)
        #expect(fromV2.model.title == "Draft")
        #expect(fromV2.model.migrationLog == ["v2->v3"])
        #expect(fromV2.version == .v3)

        // Same-version NoteV3 with empty body must decode directly without triggering
        // init(migratingFrom: NoteV2) throws.
        let v3EmptyBody = NoteV3(title: "Empty", body: "", tags: ["draft"])
        let v3Data = try encoder.encode(VersionedEnvelope(v3EmptyBody))
        let fromV3 = try decoder.decode(VersionedEnvelope<NoteV3>.self, from: v3Data)
        #expect(fromV3.model == v3EmptyBody)
        #expect(fromV3.model.migrationLog.isEmpty)
    }

    @Test("Migrates in memory across same, single, multi-hop, and constrained existential values")
    func inMemoryMigrationAndCanMigrate() throws {
        let v1 = NoteV1(text: "Hello")
        let v2 = NoteV2(title: "Title", body: "Hello")
        let v3 = NoteV3(title: "Empty", body: "", tags: ["t"])

        #expect(try NoteV1.migrate(from: v1) == v1)
        #expect(try NoteV3.migrate(from: v3) == v3)
        #expect(try NoteV3.migrate(from: v2).migrationLog == ["v2->v3"])
        #expect(try NoteV3.migrate(from: v1).migrationLog == ["v1->v2", "v2->v3"])

        // Primary associated type allows heterogeneous same-family collections.
        let familyModels: [any Versionable<NoteVersion>] = [v1, v2, v3]
        let migratedModels = try familyModels.map { model in
            try NoteV3.migrate(from: model)
        }

        #expect(migratedModels.count == 3)
        #expect(migratedModels[0].body == "Hello")
        #expect(migratedModels[1].title == "Title")
        #expect(migratedModels[2] == v3)

        #expect(NoteV3.canMigrate(from: v1))
        #expect(NoteV3.canMigrate(from: v2))
        #expect(NoteV3.canMigrate(from: v3))
        #expect(NoteV1.canMigrate(from: v1))
        #expect(!NoteV1.canMigrate(from: v3))
        #expect(!NoteV2.canMigrate(from: v3))

        #expect(
            throws: VersionMigrationError<NoteVersion>
                .sourceHasHigherVersionThanDestination(
                    source: .v3,
                    destination: .v1
                )
        ) {
            try NoteV1.migrate(from: v3)
        }

        #expect(
            throws: VersionMigrationError<NoteVersion>
                .sourceHasHigherVersionThanDestination(
                    source: .v3,
                    destination: .v2
                )
        ) {
            try NoteV2.migrate(from: v3)
        }
    }

    @Test("Supports primitive-backed, array-backed, and enum-backed Codable models")
    func nonStructPayloads() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let primitiveData = try encoder.encode(VersionedEnvelope(PrimitivePayloadV1(rawValue: 42)))
        let primitiveDecoded = try decoder.decode(VersionedEnvelope<PrimitivePayloadV2>.self, from: primitiveData)
        #expect(primitiveDecoded.model == PrimitivePayloadV2(text: "42"))

        let arrayData = try encoder.encode(VersionedEnvelope(ArrayPayloadV1(items: ["a", "b"])))
        let arrayDecoded = try decoder.decode(VersionedEnvelope<ArrayPayloadV2>.self, from: arrayData)
        #expect(arrayDecoded.model == ArrayPayloadV2(items: ["a", "b"]))

        let enumData = try encoder.encode(VersionedEnvelope(TimeIntervalSelection.custom(90)))
        let enumDecoded = try decoder.decode(VersionedEnvelope<TimeIntervalSelection>.self, from: enumData)
        #expect(enumDecoded.model == .custom(90))
    }

    @Test("Propagates consumer errors unchanged from decoding and in-memory migration")
    func propagatesConsumerErrorsUnchanged() throws {
        let emptyV1 = NoteV1(text: "")
        let encoded = try JSONEncoder().encode(VersionedEnvelope(emptyV1))

        #expect(throws: NoteMigrationError.emptyBody) {
            try JSONDecoder().decode(VersionedEnvelope<NoteV3>.self, from: encoded)
        }

        #expect(throws: NoteMigrationError.emptyBody) {
            try NoteV3.migrate(from: emptyV1)
        }

        // Consumer-thrown VersionMigrationError.ineligibleForMigration must not be rewritten by outer hops.
        let encodedConsumerRejection = try JSONEncoder().encode(VersionedEnvelope(ConsumerRejectV1(allowed: false)))

        let expectedConsumerError = VersionMigrationError<ConsumerRejectVersion>
            .ineligibleForMigration(
                source: .v1,
                destination: .v2
            )

        #expect(throws: expectedConsumerError) {
            try JSONDecoder().decode(VersionedEnvelope<ConsumerRejectV3>.self, from: encodedConsumerRejection)
        }

        #expect(throws: expectedConsumerError) {
            try ConsumerRejectV3.migrate(from: ConsumerRejectV1(allowed: false))
        }
    }

    @Test("Round-trips single-version model")
    func singleVersionRoundTrip() throws {
        let original = VersionedEnvelope(NoteV1(text: "Single"))
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(VersionedEnvelope<NoteV1>.self, from: encoded)

        #expect(decoded == original)
        #expect(decoded.version == .v1)
    }

    @Test("Supports split-extension Versionable and DecodableVersionable conformances")
    func splitExtensionConformances() throws {
        let data = try JSONEncoder().encode(VersionedEnvelope(SplitModelV1(count: 7)))
        let decoded = try JSONDecoder().decode(VersionedEnvelope<SplitModelV2>.self, from: data)

        #expect(decoded.version == .v2)
        #expect(decoded.model == SplitModelV2(description: "count=7"))
        #expect(try SplitModelV2.migrate(from: SplitModelV1(count: 3)) == SplitModelV2(description: "count=3"))
    }

    @Test("Isolates internal chain recursion from consumer-defined migrate(from:) shadows")
    func consumerMigrateShadowingIsolation() throws {
        // ShadowingV2 declares its own static migrate(from:) returning a sentinel value;
        // migrating ShadowingV1 -> ShadowingV3 must traverse init(migratingFrom:) cleanly without hitting the shadow.
        let migrated = try ShadowingV3.migrate(from: ShadowingV1(value: "real"))
        #expect(migrated == ShadowingV3(value: "real:v2:v3"))
    }
}

private enum GappedVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 10
    case v3 = 20
}

private struct GappedV1: Codable, Equatable, Sendable {
    let value: Int
}

extension GappedV1: DecodableVersionable {
    static let version: GappedVersion = .v1
}

private struct GappedV2: Codable, Equatable, Sendable {
    let value: Int
}

extension GappedV2: DecodableVersionable {
    static let version: GappedVersion = .v2

    init(migratingFrom previous: GappedV1) {
        value = previous.value + 10
    }
}

private struct GappedV3: Codable, Equatable, Sendable {
    let value: Int
}

extension GappedV3: DecodableVersionable {
    static let version: GappedVersion = .v3

    init(migratingFrom previous: GappedV2) {
        value = previous.value + 10
    }
}

private enum ZeroBasedVersion: UInt, ModelVersion {
    case v0 = 0
    case v1 = 1
}

private struct ZeroBasedV0: Codable, Equatable, Sendable {
    let label: String
}

extension ZeroBasedV0: DecodableVersionable {
    static let version: ZeroBasedVersion = .v0
}

private struct ZeroBasedV1: Codable, Equatable, Sendable {
    let label: String
}

extension ZeroBasedV1: DecodableVersionable {
    static let version: ZeroBasedVersion = .v1

    init(migratingFrom previous: ZeroBasedV0) {
        label = "\(previous.label):v1"
    }
}

private enum ConsumerRejectVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
}

private struct ConsumerRejectV1: Codable, Equatable, Sendable {
    let allowed: Bool
}

extension ConsumerRejectV1: DecodableVersionable {
    static let version: ConsumerRejectVersion = .v1
}

private struct ConsumerRejectV2: Codable, Equatable, Sendable {
    let allowed: Bool
}

extension ConsumerRejectV2: DecodableVersionable {
    static let version: ConsumerRejectVersion = .v2

    init(migratingFrom previous: ConsumerRejectV1) throws {
        guard previous.allowed else {
            throw VersionMigrationError<ConsumerRejectVersion>
                .ineligibleForMigration(
                    source: .v1,
                    destination: .v2
                )
        }

        allowed = previous.allowed
    }
}

private struct ConsumerRejectV3: Codable, Equatable, Sendable {
    let allowed: Bool
}

extension ConsumerRejectV3: DecodableVersionable {
    static let version: ConsumerRejectVersion = .v3

    init(migratingFrom previous: ConsumerRejectV2) {
        allowed = previous.allowed
    }
}

private enum ActionVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

private struct ActionV1 {
    let run: () -> Int
}

extension ActionV1: Versionable {
    static let version: ActionVersion = .v1
}

private struct ActionV2 {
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

private enum SplitVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

private struct SplitModelV1: Codable, Equatable, Sendable {
    let count: Int
}

extension SplitModelV1: DecodableVersionable {}

extension SplitModelV1: Versionable {
    static let version: SplitVersion = .v1
}

private struct SplitModelV2: Codable, Equatable, Sendable {
    let description: String
}

extension SplitModelV2: DecodableVersionable {}

extension SplitModelV2: Versionable {
    static let version: SplitVersion = .v2

    init(migratingFrom previous: SplitModelV1) {
        description = "count=\(previous.count)"
    }
}

private enum DecodeOnlyVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

private struct DecodeOnlyV1: Decodable, Equatable, Sendable {
    let legacyName: String
}

extension DecodeOnlyV1: DecodableVersionable {
    static let version: DecodeOnlyVersion = .v1
}

private struct CodableLatestV2: CodableVersionable, Equatable, Sendable {
    static let version: DecodeOnlyVersion = .v2
    let name: String

    init(migratingFrom previous: DecodeOnlyV1) {
        name = previous.legacyName
    }

    init(name: String) {
        self.name = name
    }
}

private enum PrimitiveVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

private struct PrimitivePayloadV1: RawRepresentable, Codable, Equatable, Sendable {
    let rawValue: Int
}

extension PrimitivePayloadV1: DecodableVersionable {
    static let version: PrimitiveVersion = .v1
}

private struct PrimitivePayloadV2: Codable, Equatable, Sendable {
    let text: String
}

extension PrimitivePayloadV2: DecodableVersionable {
    static let version: PrimitiveVersion = .v2

    init(migratingFrom previous: PrimitivePayloadV1) {
        text = String(previous.rawValue)
    }
}

private enum ArrayVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

private struct ArrayPayloadV1: Equatable, Sendable {
    let items: [String]
}

extension ArrayPayloadV1: Decodable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        items = try container.decode([String].self)
    }
}

extension ArrayPayloadV1: DecodableVersionable {
    static let version: ArrayVersion = .v1
}

extension ArrayPayloadV1: Encodable {
    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(items)
    }
}

private struct ArrayPayloadV2: Codable, Equatable, Sendable {
    let items: [String]
}

extension ArrayPayloadV2: DecodableVersionable {
    static let version: ArrayVersion = .v2

    init(migratingFrom previous: ArrayPayloadV1) {
        items = previous.items
    }
}

private struct DirectDecodeProbe<Model> where Model: DecodableVersionable, Model.Version == NoteVersion {
    let model: Model
}

extension DirectDecodeProbe: Decodable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: VersionedEnvelope<Model>.CodingKeys.self)
        model = try Model.decode(rawVersion: 2, from: container, forKey: .model)
    }
}

private struct DirectDecodeHigherProbe<Model> where Model: DecodableVersionable, Model.Version == NoteVersion {
    let model: Model
}

extension DirectDecodeHigherProbe: Decodable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: VersionedEnvelope<Model>.CodingKeys.self)
        model = try Model.decode(rawVersion: 3, from: container, forKey: .model)
    }
}

private enum ShadowingVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
}

private struct ShadowingV1: Equatable, Sendable {
    let value: String
}

extension ShadowingV1: Versionable {
    static let version: ShadowingVersion = .v1
}

private struct ShadowingV2: Equatable, Sendable {
    let value: String

    static func migrate<Source>(from source: Source) throws -> Self
    where Source: Versionable, Source.Version == ShadowingVersion {
        Self(value: "shadowed")
    }
}

extension ShadowingV2: Versionable {
    static let version: ShadowingVersion = .v2

    init(migratingFrom previous: ShadowingV1) {
        value = "\(previous.value):v2"
    }
}

private struct ShadowingV3: Equatable, Sendable {
    let value: String
}

extension ShadowingV3: Versionable {
    static let version: ShadowingVersion = .v3

    init(migratingFrom previous: ShadowingV2) {
        value = "\(previous.value):v3"
    }
}
