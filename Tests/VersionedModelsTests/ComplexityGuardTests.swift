import Foundation
import Testing
import VersionedModels

@Suite("Linear Complexity Guards", .serialized)
struct ComplexityGuardTests {
    @Test("Dispatches 15-hop decode, migrate, and canMigrate in O(N) hops and exact migration counts")
    func linearHopComplexityAcrossFifteenHops() throws {
        let hops = 15
        let maxVersionReads = 4 * hops + 8

        // 1. 15-hop JSON decode (v1 -> M16).
        let v1JSON = Data(#"{"version": 1, "model": {"value": 1}}"#.utf8)
        Chain15Counter.shared.reset()
        let decoded = try JSONDecoder().decode(VersionedEnvelope<Chain15M16>.self, from: v1JSON)
        let decodeSnapshot = Chain15Counter.shared.snapshot()

        #expect(decoded.model.value == 16)
        #expect(decodeSnapshot.migrations == hops)
        #expect(decodeSnapshot.versionReads <= maxVersionReads)

        // 2. 15-hop in-memory migrate (M1 -> M16).
        Chain15Counter.shared.reset()
        let migrated = try Chain15M16.migrate(from: Chain15M1(value: 1))
        let migrateSnapshot = Chain15Counter.shared.snapshot()

        #expect(migrated.value == 16)
        #expect(migrateSnapshot.migrations == hops)
        #expect(migrateSnapshot.versionReads <= maxVersionReads)

        // 3. Same-version JSON decode (v16 -> M16) runs 0 migrations and O(1) version reads.
        let v16JSON = Data(#"{"version": 16, "model": {"value": 99}}"#.utf8)
        Chain15Counter.shared.reset()
        let sameVersion = try JSONDecoder().decode(VersionedEnvelope<Chain15M16>.self, from: v16JSON)
        let sameSnapshot = Chain15Counter.shared.snapshot()

        #expect(sameVersion.model.value == 99)
        #expect(sameSnapshot.migrations == 0)
        #expect(sameSnapshot.versionReads <= 8)

        // 4. canMigrate(from:) runs 0 migrations and O(N) version reads.
        Chain15Counter.shared.reset()
        #expect(Chain15M16.canMigrate(from: Chain15M1(value: 1)))
        let canMigrateSnapshot = Chain15Counter.shared.snapshot()

        #expect(canMigrateSnapshot.migrations == 0)
        #expect(canMigrateSnapshot.versionReads <= maxVersionReads)

        // 5. canMigrate(fromVersion:) runs 0 migrations and O(N) version reads.
        Chain15Counter.shared.reset()
        #expect(Chain15M16.canMigrate(fromVersion: .v1))
        let fromVersionSnapshot = Chain15Counter.shared.snapshot()

        #expect(fromVersionSnapshot.migrations == 0)
        #expect(fromVersionSnapshot.versionReads <= maxVersionReads)

        // 6. canMigrate(fromVersion:) on a future version short-circuits in O(1) without walking the chain.
        Chain15Counter.shared.reset()
        #expect(!Chain15M16.canMigrate(fromVersion: .v17))
        let futureSnapshot = Chain15Counter.shared.snapshot()

        #expect(futureSnapshot.migrations == 0)
        #expect(futureSnapshot.versionReads <= 2)
    }
}

private final class Chain15Counter: @unchecked Sendable {
    static let shared = Chain15Counter()

    private let lock = NSLock()
    private var migrationCount = 0
    private var versionReadCount = 0

    func recordMigration() {
        lock.lock()
        migrationCount += 1
        lock.unlock()
    }

    func recordVersionRead() {
        lock.lock()
        versionReadCount += 1
        lock.unlock()
    }

    func reset() {
        lock.lock()
        migrationCount = 0
        versionReadCount = 0
        lock.unlock()
    }

    func snapshot() -> (migrations: Int, versionReads: Int) {
        lock.lock()
        let result = (migrationCount, versionReadCount)
        lock.unlock()

        return result
    }
}

private enum Chain15Version: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
    case v4 = 4
    case v5 = 5
    case v6 = 6
    case v7 = 7
    case v8 = 8
    case v9 = 9
    case v10 = 10
    case v11 = 11
    case v12 = 12
    case v13 = 13
    case v14 = 14
    case v15 = 15
    case v16 = 16
    case v17 = 17
}

private struct Chain15M1: Codable, Equatable {
    let value: Int
}

extension Chain15M1: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v1
    }
}

private struct Chain15M2: Codable, Equatable {
    let value: Int
}

extension Chain15M2: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v2
    }

    init(migratingFrom previous: Chain15M1) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M3: Codable, Equatable {
    let value: Int
}

extension Chain15M3: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v3
    }

    init(migratingFrom previous: Chain15M2) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M4: Codable, Equatable {
    let value: Int
}

extension Chain15M4: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v4
    }

    init(migratingFrom previous: Chain15M3) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M5: Codable, Equatable {
    let value: Int
}

extension Chain15M5: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v5
    }

    init(migratingFrom previous: Chain15M4) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M6: Codable, Equatable {
    let value: Int
}

extension Chain15M6: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v6
    }

    init(migratingFrom previous: Chain15M5) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M7: Codable, Equatable {
    let value: Int
}

extension Chain15M7: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v7
    }

    init(migratingFrom previous: Chain15M6) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M8: Codable, Equatable {
    let value: Int
}

extension Chain15M8: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v8
    }

    init(migratingFrom previous: Chain15M7) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M9: Codable, Equatable {
    let value: Int
}

extension Chain15M9: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v9
    }

    init(migratingFrom previous: Chain15M8) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M10: Codable, Equatable {
    let value: Int
}

extension Chain15M10: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v10
    }

    init(migratingFrom previous: Chain15M9) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M11: Codable, Equatable {
    let value: Int
}

extension Chain15M11: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v11
    }

    init(migratingFrom previous: Chain15M10) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M12: Codable, Equatable {
    let value: Int
}

extension Chain15M12: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v12
    }

    init(migratingFrom previous: Chain15M11) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M13: Codable, Equatable {
    let value: Int
}

extension Chain15M13: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v13
    }

    init(migratingFrom previous: Chain15M12) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M14: Codable, Equatable {
    let value: Int
}

extension Chain15M14: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v14
    }

    init(migratingFrom previous: Chain15M13) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M15: Codable, Equatable {
    let value: Int
}

extension Chain15M15: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v15
    }

    init(migratingFrom previous: Chain15M14) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}

private struct Chain15M16: Codable, Equatable {
    let value: Int
}

extension Chain15M16: DecodableVersionable {
    static var version: Chain15Version {
        Chain15Counter.shared.recordVersionRead()

        return .v16
    }

    init(migratingFrom previous: Chain15M15) {
        Chain15Counter.shared.recordMigration()
        value = previous.value + 1
    }
}
