import Foundation
import Testing
import VersionedModels

@Suite("Error Discrimination and Forward Compatibility")
struct ErrorDiscriminationTests {
    @Test("Provides diagnostic descriptions for all library error cases")
    func errorDescriptionsAreNonEmptyAndInformative() {
        let futurePayload = VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(
            source: 9,
            destination: 3
        )

        #expect(futurePayload.description.contains("9"))
        #expect(futurePayload.description.contains("3"))
        #expect(
            String(reflecting: futurePayload)
                == "VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source: 9, destination: 3)"
        )

        let unknownPayload = VersionedPayloadDecodingError.versionUnknown(2)
        #expect(unknownPayload.description.contains("2"))
        #expect(String(reflecting: unknownPayload) == "VersionedPayloadDecodingError.versionUnknown(2)")

        let higherMigration = VersionMigrationError<NoteVersion>
            .sourceHasHigherVersionThanDestination(
                source: .v3,
                destination: .v1
            )

        #expect(higherMigration.description.contains("NoteVersion.v3 (3)"))
        #expect(higherMigration.description.contains("NoteVersion.v1 (1)"))
        #expect(
            String(reflecting: higherMigration)
                == "VersionMigrationError<NoteVersion>.sourceHasHigherVersionThanDestination(source: .v3, destination: .v1)"
        )

        let ineligibleMigration = VersionMigrationError<NoteVersion>
            .ineligibleForMigration(
                source: .v1,
                destination: .v3
            )

        #expect(
            ineligibleMigration.description
                == "NoteVersion.v1 (1) is ineligible for migration to NoteVersion.v3 (3)."
        )
        #expect(
            String(reflecting: ineligibleMigration)
                == "VersionMigrationError<NoteVersion>.ineligibleForMigration(source: .v1, destination: .v3)"
        )

        let invalidChain = VersionMigrationError<NoteVersion>
            .invalidMigrationChain(
                version: .v1,
                previousVersion: .v2
            )

        #expect(invalidChain.description.contains("NoteVersion.v1 (1)"))
        #expect(invalidChain.description.contains("NoteVersion.v2 (2)"))
        #expect(
            String(reflecting: invalidChain)
                == "VersionMigrationError<NoteVersion>.invalidMigrationChain(version: .v1, previousVersion: .v2)"
        )

        let incompleteChain = VersionMigrationError<NoteVersion>
            .incompleteMigrationChain(
                destination: .v3,
                missingVersions: [.v1, .v2]
            )

        #expect(incompleteChain.description.contains("NoteVersion.v3 (3)"))
        #expect(incompleteChain.description.contains("NoteVersion.v1 (1)"))
        #expect(incompleteChain.description.contains("NoteVersion.v2 (2)"))
        #expect(
            String(reflecting: incompleteChain)
                == "VersionMigrationError<NoteVersion>.incompleteMigrationChain(destination: .v3, missingVersions: [.v1, .v2])"
        )
    }

    @Test("Propagates underlying DecodingError for malformed version or model payloads")
    func propagatesUnderlyingDecodingErrors() {
        let decoder = JSONDecoder()

        let negativeVersion = Data(#"{"version": -1, "model": {}}"#.utf8)

        #expect(throws: DecodingError.self) {
            try decoder.decode(VersionedEnvelope<NoteV3>.self, from: negativeVersion)
        }

        let stringVersion = Data(#"{"version": "1", "model": {}}"#.utf8)

        do {
            _ = try decoder.decode(VersionedEnvelope<NoteV3>.self, from: stringVersion)
            Issue.record("Expected DecodingError.typeMismatch")
        } catch DecodingError.typeMismatch {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let missingVersion = Data(#"{"model": {}}"#.utf8)

        do {
            _ = try decoder.decode(VersionedEnvelope<NoteV3>.self, from: missingVersion)
            Issue.record("Expected DecodingError.keyNotFound for version")
        } catch DecodingError.keyNotFound(let key, _) {
            #expect(key.stringValue == "version")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let missingModel = Data(#"{"version": 1}"#.utf8)

        do {
            _ = try decoder.decode(VersionedEnvelope<NoteV3>.self, from: missingModel)
            Issue.record("Expected DecodingError.keyNotFound for model")
        } catch DecodingError.keyNotFound(let key, _) {
            #expect(key.stringValue == "model")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let corruptModel = Data(#"{"version": 1, "model": {"wrong": true}}"#.utf8)

        #expect(throws: DecodingError.self) {
            try decoder.decode(VersionedEnvelope<NoteV3>.self, from: corruptModel)
        }
    }

    @Test("Rejects future versions before touching model payload")
    func rejectsFutureVersionsBeforeTouchingModel() {
        let decoder = JSONDecoder()

        let incompatibleModel = Data(#"{"version": 99, "model": "not-an-object"}"#.utf8)

        #expect(
            throws: VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source: 99, destination: 3)
        ) {
            try decoder.decode(VersionedEnvelope<NoteV3>.self, from: incompatibleModel)
        }

        let missingModel = Data(#"{"version": 99}"#.utf8)

        #expect(
            throws: VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source: 99, destination: 3)
        ) {
            try decoder.decode(VersionedEnvelope<NoteV3>.self, from: missingModel)
        }

        let uintMax = Data("{\"version\": \(UInt.max), \"model\": {}}".utf8)

        #expect(
            throws: VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(
                source: UInt.max,
                destination: 3
            )
        ) {
            try decoder.decode(VersionedEnvelope<NoteV3>.self, from: uintMax)
        }

        let knownHigherVersion = Data(#"{"version": 3, "model": {"title":"A","body":"B","tags":[]}}"#.utf8)

        #expect(
            throws: VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(
                source: NoteVersion.v3,
                destination: NoteVersion.v2
            )
        ) {
            try decoder.decode(VersionedEnvelope<NoteV2>.self, from: knownHigherVersion)
        }
    }

    @Test("Throws ineligibleForMigration for retired and skipped versions without recursing infinitely")
    func rejectsRetiredAndSkippedVersions() {
        let decoder = JSONDecoder()

        let retiredV1JSON = Data(#"{"version": 1, "model": {"legacy": true}}"#.utf8)

        #expect(
            throws: VersionMigrationError<RetiredVersion>.ineligibleForMigration(source: .v1, destination: .v3)
        ) {
            try decoder.decode(VersionedEnvelope<RetiredV3>.self, from: retiredV1JSON)
        }

        #expect(
            throws: VersionMigrationError<RetiredVersion>.ineligibleForMigration(source: .v1, destination: .v2)
        ) {
            try decoder.decode(VersionedEnvelope<RetiredV2>.self, from: retiredV1JSON)
        }

        #expect(
            throws: VersionMigrationError<RetiredVersion>.ineligibleForMigration(source: .v1, destination: .v3)
        ) {
            try RetiredV3.migrate(from: RetiredV1())
        }

        #expect(
            throws: VersionMigrationError<RetiredVersion>.ineligibleForMigration(source: .v1, destination: .v2)
        ) {
            try RetiredV2.migrate(from: RetiredV1())
        }

        // Skipped middle version (.v2 < .v4, chain is V1 -> V3 -> V4) must report
        // ineligibleForMigration rather than sourceHasHigherVersionThanDestination.
        let skippedV2JSON = Data(#"{"version": 2, "model": {"unused": true}}"#.utf8)

        #expect(
            throws: VersionMigrationError<SkippedVersion>.ineligibleForMigration(source: .v2, destination: .v4)
        ) {
            try decoder.decode(VersionedEnvelope<SkippedV4>.self, from: skippedV2JSON)
        }

        #expect(
            throws: VersionMigrationError<SkippedVersion>.ineligibleForMigration(source: .v2, destination: .v4)
        ) {
            try SkippedV4.migrate(from: SkippedV2())
        }

        // Distinct Swift type sharing the same version raw value is not in NoteV3's chain.
        #expect(
            throws: VersionMigrationError<NoteVersion>.ineligibleForMigration(source: .v1, destination: .v3)
        ) {
            try NoteV3.migrate(from: AlternateNoteV1())
        }

        // Deep 5-hop chain with retired v1 (V2 -> V3 -> V4 -> V5) reports destination: .v5, not .v2.
        let deepRetiredV1JSON = Data(#"{"version": 1, "model": {}}"#.utf8)

        #expect(
            throws: VersionMigrationError<DeepRetiredVersion>.ineligibleForMigration(source: .v1, destination: .v5)
        ) {
            try decoder.decode(VersionedEnvelope<DeepRetiredV5>.self, from: deepRetiredV1JSON)
        }

        #expect(
            throws: VersionMigrationError<DeepRetiredVersion>.ineligibleForMigration(source: .v1, destination: .v5)
        ) {
            try DeepRetiredV5.migrate(from: DeepRetiredV1())
        }
    }

    @Test("Rejects unknown versions below destination before touching model payload")
    func rejectsUnknownVersionsBeforeTouchingModel() {
        let decoder = JSONDecoder()

        let zeroVersion = Data(#"{"version": 0, "model": "anything"}"#.utf8)

        #expect(throws: VersionedPayloadDecodingError.versionUnknown(0)) {
            try decoder.decode(VersionedEnvelope<NoteV3>.self, from: zeroVersion)
        }

        let gapVersion = Data(#"{"version": 2, "model": "anything"}"#.utf8)

        #expect(throws: VersionedPayloadDecodingError.versionUnknown(2)) {
            try decoder.decode(VersionedEnvelope<SparseV3>.self, from: gapVersion)
        }
    }
}

private enum SparseVersion: UInt, ModelVersion {
    case v1 = 1
    case v3 = 3
}

private struct SparseV1: Codable, Equatable, Sendable {}

extension SparseV1: DecodableVersionable {
    static let version: SparseVersion = .v1
}

private struct SparseV3: Codable, Equatable, Sendable {}

extension SparseV3: DecodableVersionable {
    static let version: SparseVersion = .v3

    init(migratingFrom previous: SparseV1) {}
}

private enum RetiredVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
}

private struct RetiredV1: Codable, Equatable, Sendable {}

extension RetiredV1: DecodableVersionable {
    static let version: RetiredVersion = .v1
}

private struct RetiredV2: Codable, Equatable, Sendable {}

extension RetiredV2: DecodableVersionable {
    static let version: RetiredVersion = .v2
}

private struct RetiredV3: Codable, Equatable, Sendable {}

extension RetiredV3: DecodableVersionable {
    static let version: RetiredVersion = .v3

    init(migratingFrom previous: RetiredV2) {}
}

private enum SkippedVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
    case v4 = 4
}

private struct SkippedV1: Codable, Equatable, Sendable {}

extension SkippedV1: DecodableVersionable {
    static let version: SkippedVersion = .v1
}

private struct SkippedV2: Codable, Equatable, Sendable {}

extension SkippedV2: DecodableVersionable {
    static let version: SkippedVersion = .v2
}

private struct SkippedV3: Codable, Equatable, Sendable {}

extension SkippedV3: DecodableVersionable {
    static let version: SkippedVersion = .v3

    init(migratingFrom previous: SkippedV1) {}
}

private struct SkippedV4: Codable, Equatable, Sendable {}

extension SkippedV4: DecodableVersionable {
    static let version: SkippedVersion = .v4

    init(migratingFrom previous: SkippedV3) {}
}

private struct AlternateNoteV1 {}

extension AlternateNoteV1: Versionable {
    static let version: NoteVersion = .v1
}

private enum DeepRetiredVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
    case v4 = 4
    case v5 = 5
}

private struct DeepRetiredV1: Codable, Equatable, Sendable {}

extension DeepRetiredV1: DecodableVersionable {
    static let version: DeepRetiredVersion = .v1
}

private struct DeepRetiredV2: Codable, Equatable, Sendable {}

extension DeepRetiredV2: DecodableVersionable {
    static let version: DeepRetiredVersion = .v2
}

private struct DeepRetiredV3: Codable, Equatable, Sendable {}

extension DeepRetiredV3: DecodableVersionable {
    static let version: DeepRetiredVersion = .v3

    init(migratingFrom previous: DeepRetiredV2) {}
}

private struct DeepRetiredV4: Codable, Equatable, Sendable {}

extension DeepRetiredV4: DecodableVersionable {
    static let version: DeepRetiredVersion = .v4

    init(migratingFrom previous: DeepRetiredV3) {}
}

private struct DeepRetiredV5: Codable, Equatable, Sendable {}

extension DeepRetiredV5: DecodableVersionable {
    static let version: DeepRetiredVersion = .v5

    init(migratingFrom previous: DeepRetiredV4) {}
}
