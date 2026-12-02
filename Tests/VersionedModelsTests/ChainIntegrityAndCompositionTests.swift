import Foundation
import Testing
import VersionedModels

@Suite("Chain Integrity, Composition, and Concurrency")
struct ChainIntegrityAndCompositionTests {
    @Test("Composes envelopes inside container structs and mixed-version arrays")
    func compositionInStructsAndMixedArrays() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let documentV1 = DocumentWithV1(id: "doc-1", note: VersionedEnvelope(NoteV1(text: "Embedded")))
        let encodedDocument = try encoder.encode(documentV1)
        let decodedDocument = try decoder.decode(DocumentWithV3.self, from: encodedDocument)

        #expect(decodedDocument.id == "doc-1")
        #expect(decodedDocument.note.version == .v3)
        #expect(decodedDocument.note.model.body == "Embedded")
        #expect(decodedDocument.note.model.migrationLog == ["v1->v2", "v2->v3"])

        let mixedJSON = Data(
            """
            [
                {"version": 1, "model": {"text": "One"}},
                {"version": 2, "model": {"title": "Two", "body": "Body Two"}},
                {"version": 3, "model": {"title": "Three", "body": "Body Three", "tags": ["latest"]}}
            ]
            """
            .utf8
        )

        let decodedArray = try decoder.decode([VersionedEnvelope<NoteV3>].self, from: mixedJSON)

        #expect(decodedArray.count == 3)
        #expect(decodedArray.map(\.version) == [.v3, .v3, .v3])
        #expect(decodedArray[0].model.body == "One")
        #expect(decodedArray[0].model.migrationLog == ["v1->v2", "v2->v3"])
        #expect(decodedArray[1].model.title == "Two")
        #expect(decodedArray[1].model.migrationLog == ["v2->v3"])
        #expect(decodedArray[2].model.tags == ["latest"])
        #expect(decodedArray[2].model.migrationLog.isEmpty)
    }

    @Test("Verifies ModelVersion, VersionedEnvelope, and error conformances across Swift 6 task boundaries")
    func conformancesAndConcurrency() async throws {
        #expect(NoteVersion.v1 < NoteVersion.v2)
        #expect(NoteVersion.v2 < NoteVersion.v3)
        #expect(!(NoteVersion.v2 < NoteVersion.v1))
        #expect(NoteVersion.v1.id == .v1)
        #expect(Array(NoteVersion.allCases) == [.v1, .v2, .v3])

        let versionSet: Set<NoteVersion> = [.v1, .v2, .v1]
        #expect(versionSet == [.v1, .v2])

        let encodedVersion = try JSONEncoder().encode(NoteVersion.v2)
        #expect(try JSONDecoder().decode(NoteVersion.self, from: encodedVersion) == .v2)

        let envelopeA = VersionedEnvelope(NoteV1(text: "Concurrent"))
        let envelopeB = VersionedEnvelope(NoteV1(text: "Concurrent"))
        let envelopeSet: Set<VersionedEnvelope<NoteV1>> = [envelopeA, envelopeB]
        #expect(envelopeA == envelopeB)
        #expect(envelopeSet.count == 1)

        let decodingErrors: Set<VersionedPayloadDecodingError> = [
            .sourceHasHigherVersionThanDestination(source: 2, destination: 1),
            .versionUnknown(0),
        ]

        #expect(decodingErrors.count == 2)

        let migrationErrors: Set<VersionMigrationError<NoteVersion>> = [
            .sourceHasHigherVersionThanDestination(source: .v3, destination: .v1),
            .ineligibleForMigration(source: .v1, destination: .v3),
            .invalidMigrationChain(version: .v1, previousVersion: .v2),
            .incompleteMigrationChain(destination: .v3, missingVersions: [.v1]),
        ]

        #expect(migrationErrors.count == 4)

        let scopes: Set<MigrationChainValidationScope<NoteVersion>> = [
            .allVersions,
            .upToCurrentVersion,
            .from(.v2),
            .range(from: .v1, through: .v2),
            .excluding([.v1]),
        ]
        #expect(scopes.count == 5)

        // Pass envelope, version, and errors across a Task isolation boundary under Swift 6 strict concurrency.
        let transferred = await Task {
            (envelopeA, NoteVersion.v1, decodingErrors, migrationErrors)
        }
        .value

        #expect(transferred.0 == envelopeA)
        #expect(transferred.1 == .v1)
        #expect(transferred.2 == decodingErrors)
        #expect(transferred.3 == migrationErrors)
    }

    @Test("Detects self-referential, cyclic, duplicate, and reversed migration chains without stack overflow")
    func detectsMisconfiguredChains() throws {
        let decoder = JSONDecoder()

        #expect(SelfLoopV2.canMigrate(from: SelfLoopV2()))
        #expect(try SelfLoopV2.migrate(from: SelfLoopV2()) == SelfLoopV2())
        #expect(!SelfLoopV2.canMigrate(from: BrokenV1()))
        #expect(!SelfLoopV2.canMigrate(fromVersion: .v1))
        #expect(SelfLoopV2.canMigrate(fromVersion: .v2))

        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v2,
                    previousVersion: .v2
                )
        ) {
            try SelfLoopV2.validateMigrationChain()
        }

        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v2,
                    previousVersion: .v2
                )
        ) {
            try decoder.decode(
                VersionedEnvelope<SelfLoopV2>.self,
                from: Data(#"{"version": 1, "model": {}}"#.utf8)
            )
        }

        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v2,
                    previousVersion: .v2
                )
        ) {
            try SelfLoopV2.migrate(from: BrokenV1())
        }

        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v2,
                    previousVersion: .v3
                )
        ) {
            try CycleV3.validateMigrationChain()
        }

        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v2,
                    previousVersion: .v3
                )
        ) {
            try decoder.decode(
                VersionedEnvelope<CycleV3>.self,
                from: Data(#"{"version": 1, "model": {}}"#.utf8)
            )
        }

        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v2,
                    previousVersion: .v3
                )
        ) {
            try CycleV3.migrate(from: BrokenV1())
        }

        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v1,
                    previousVersion: .v1
                )
        ) {
            try DuplicateV1B.validateMigrationChain()
        }

        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v1,
                    previousVersion: .v2
                )
        ) {
            try ReversedLowerV1.validateMigrationChain()
        }

        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v1,
                    previousVersion: .v2
                )
        ) {
            try ReversedWrapperV3.migrate(from: BrokenV1())
        }
    }

    @Test("Enforces rawValue ordering even when a ModelVersion overrides Comparable.<")
    func enforcesRawValueOrderingDespiteCustomComparable() throws {
        let v1Data = try JSONEncoder().encode(VersionedEnvelope(CustomComparableV1(value: "ok")))
        let decoded = try JSONDecoder().decode(VersionedEnvelope<CustomComparableV2>.self, from: v1Data)

        #expect(decoded.version == .v2)
        #expect(decoded.model == CustomComparableV2(value: "ok"))
        #expect(
            try CustomComparableV2.migrate(from: CustomComparableV1(value: "mem")) == CustomComparableV2(value: "mem")
        )
        try CustomComparableV2.validateMigrationChain(scope: .upToCurrentVersion)
        try CustomComparableV2.validateMigrationChain(scope: .range(from: .v1, through: .v2))
        try CustomComparableV2.validateMigrationChain(scope: .excluding([.v3, .v4]))
        #expect(
            throws: VersionMigrationError<CustomComparableVersion>
                .incompleteMigrationChain(
                    destination: .v2,
                    missingVersions: [.v3, .v4]
                )
        ) {
            try CustomComparableV2.validateMigrationChain(scope: .from(.v2))
        }

        #expect(
            throws: VersionMigrationError<CustomComparableVersion>
                .incompleteMigrationChain(
                    destination: .v2,
                    missingVersions: [.v3, .v4]
                )
        ) {
            try CustomComparableV2.validateMigrationChain(scope: .allVersions)
        }

        #expect(
            throws: VersionMigrationError<CustomComparableVersion>
                .invalidMigrationChain(
                    version: .v2,
                    previousVersion: .v2
                )
        ) {
            try CustomComparableSelfLoopV2.validateMigrationChain()
        }
    }

    @Test("Validates complete chains and reports missing versions for both validation scopes")
    func validateMigrationChainScopes() throws {
        try NoteV3.validateMigrationChain()
        try NoteV3.validateMigrationChain(scope: .upToCurrentVersion)
        #expect(try NoteV3.reachableVersions() == [.v1, .v2, .v3])

        // Intermediate model NoteV2 passes .upToCurrentVersion but fails .allVersions (missing .v3).
        try NoteV2.validateMigrationChain(scope: .upToCurrentVersion)

        #expect(
            throws: VersionMigrationError<NoteVersion>
                .incompleteMigrationChain(
                    destination: .v2,
                    missingVersions: [.v3]
                )
        ) {
            try NoteV2.validateMigrationChain(scope: .allVersions)
        }

        // Retired chain (V2 -> V3, missing .v1) passes .from(.v2), .range(from: .v2, through: .v3), and .excluding([.v1]).
        try IncompleteV3.validateMigrationChain(scope: .from(.v2))
        try IncompleteV3.validateMigrationChain(scope: .range(from: .v2, through: .v3))
        try IncompleteV3.validateMigrationChain(scope: .excluding([.v1]))
        try IncompleteV2.validateMigrationChain(scope: .range(from: .v2, through: .v2))

        do {
            try IncompleteV3.validateMigrationChain()
            Issue.record("Expected incompleteMigrationChain")
        } catch {
            // Typed throws lets callers bind VersionMigrationError directly with no downcast.
            let typed: VersionMigrationError<IncompleteVersion> = error
            #expect(typed == .incompleteMigrationChain(destination: .v3, missingVersions: [.v1]))
        }

        do {
            _ = try SelfLoopV2.reachableVersions()
            Issue.record("Expected invalidMigrationChain")
        } catch {
            let typed: VersionMigrationError<BrokenVersion> = error
            #expect(typed == .invalidMigrationChain(version: .v2, previousVersion: .v2))
        }

        #expect(
            throws: VersionMigrationError<IncompleteVersion>
                .incompleteMigrationChain(
                    destination: .v3,
                    missingVersions: [.v1]
                )
        ) {
            try IncompleteV3.validateMigrationChain(scope: .allVersions)
        }

        #expect(
            throws: VersionMigrationError<IncompleteVersion>
                .incompleteMigrationChain(
                    destination: .v3,
                    missingVersions: [.v1]
                )
        ) {
            try IncompleteV3.validateMigrationChain(scope: .upToCurrentVersion)
        }
    }

    @Test("Validates walked links lazily during decode and migrate while full validation checks every link")
    func lazyWalkedLinkValidation() throws {
        // ReversedWrapperV3 (v3) -> ReversedLowerV1 (v1) -> ReversedHigherV2 (v2)
        // Decoding v3 directly does not touch the broken v1 -> v2 link below it.
        let v3Data = Data(#"{"version": 3, "model": {}}"#.utf8)
        let decodedV3 = try JSONDecoder().decode(VersionedEnvelope<ReversedWrapperV3>.self, from: v3Data)
        #expect(decodedV3.version == .v3)

        // Decoding v1 walks v3 -> v1 (valid) and stops at v1 without traversing v1 -> v2.
        let v1Data = Data(#"{"version": 1, "model": {}}"#.utf8)
        let decodedV1 = try JSONDecoder().decode(VersionedEnvelope<ReversedWrapperV3>.self, from: v1Data)
        #expect(decodedV1.version == .v3)

        // Decoding v2 walks past v1 into the broken v1 -> v2 link and throws invalidMigrationChain.
        let v2Data = Data(#"{"version": 2, "model": {}}"#.utf8)

        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v1,
                    previousVersion: .v2
                )
        ) {
            try JSONDecoder().decode(VersionedEnvelope<ReversedWrapperV3>.self, from: v2Data)
        }

        // Full validation always inspects every link down to the root.
        #expect(
            throws: VersionMigrationError<BrokenVersion>
                .invalidMigrationChain(
                    version: .v1,
                    previousVersion: .v2
                )
        ) {
            try ReversedWrapperV3.validateMigrationChain()
        }
    }
}

private struct DocumentWithV1: Codable, Equatable, Sendable {
    let id: String
    let note: VersionedEnvelope<NoteV1>
}

private struct DocumentWithV3: Codable, Equatable, Sendable {
    let id: String
    let note: VersionedEnvelope<NoteV3>
}

private enum BrokenVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
}

private struct BrokenV1: Codable, Equatable, Sendable {}

extension BrokenV1: DecodableVersionable {
    static let version: BrokenVersion = .v1
}

private struct SelfLoopV2: Codable, Equatable, Sendable {}

extension SelfLoopV2: DecodableVersionable {
    static let version: BrokenVersion = .v2

    init(migratingFrom previous: SelfLoopV2) {}
}

private struct CycleV2: Codable, Equatable, Sendable {}

extension CycleV2: DecodableVersionable {
    typealias Version = BrokenVersion
    static let version: BrokenVersion = .v2

    init(migratingFrom previous: CycleV3) {}
}

private struct CycleV3: Codable, Equatable, Sendable {}

extension CycleV3: DecodableVersionable {
    typealias Version = BrokenVersion
    static let version: BrokenVersion = .v3

    init(migratingFrom previous: CycleV2) {}
}

private struct DuplicateV1A: Codable, Equatable, Sendable {}

extension DuplicateV1A: DecodableVersionable {
    static let version: BrokenVersion = .v1
}

private struct DuplicateV1B: Codable, Equatable, Sendable {}

extension DuplicateV1B: DecodableVersionable {
    static let version: BrokenVersion = .v1

    init(migratingFrom previous: DuplicateV1A) {}
}

private struct ReversedHigherV2: Codable, Equatable, Sendable {}

extension ReversedHigherV2: DecodableVersionable {
    static let version: BrokenVersion = .v2
}

private struct ReversedLowerV1: Codable, Equatable, Sendable {}

extension ReversedLowerV1: DecodableVersionable {
    static let version: BrokenVersion = .v1

    init(migratingFrom previous: ReversedHigherV2) {}
}

private struct ReversedWrapperV3: Codable, Equatable, Sendable {}

extension ReversedWrapperV3: DecodableVersionable {
    static let version: BrokenVersion = .v3

    init(migratingFrom previous: ReversedLowerV1) {}
}

private enum IncompleteVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
}

private struct IncompleteV2: Codable, Equatable, Sendable {}

extension IncompleteV2: DecodableVersionable {
    static let version: IncompleteVersion = .v2
}

private struct IncompleteV3: Codable, Equatable, Sendable {}

extension IncompleteV3: DecodableVersionable {
    static let version: IncompleteVersion = .v3

    init(migratingFrom previous: IncompleteV2) {}
}

private enum CustomComparableVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
    case v4 = 4

    // Deliberately broken Comparable override to verify library guards remain well-founded over rawValue.
    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue >= rhs.rawValue
    }
}

private struct CustomComparableV1: Codable, Equatable, Sendable {
    let value: String
}

extension CustomComparableV1: DecodableVersionable {
    static let version: CustomComparableVersion = .v1
}

private struct CustomComparableV2: Codable, Equatable, Sendable {
    let value: String
}

extension CustomComparableV2: DecodableVersionable {
    static let version: CustomComparableVersion = .v2

    init(migratingFrom previous: CustomComparableV1) {
        value = previous.value
    }
}

private struct CustomComparableSelfLoopV2: Codable, Equatable, Sendable {}

extension CustomComparableSelfLoopV2: DecodableVersionable {
    static let version: CustomComparableVersion = .v2

    init(migratingFrom previous: CustomComparableSelfLoopV2) {}
}
