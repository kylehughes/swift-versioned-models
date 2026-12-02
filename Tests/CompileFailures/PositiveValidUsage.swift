import VersionedModels

enum ValidVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

struct ValidV1: Codable, Equatable {
    let text: String
}

extension ValidV1: DecodableVersionable {
    static let version: ValidVersion = .v1
}

struct ValidV2: CodableVersionable, Equatable {
    static let version: ValidVersion = .v2

    let body: String

    init(body: String) {
        self.body = body
    }

    init(migratingFrom previous: ValidV1) {
        body = previous.text
    }
}

enum CustomKeyed: KeyedVersionedPayloadFormat {
    static let modelKey = "data"
    static let versionKey = "v"
}

enum CustomFlat: FlattenedVersionedPayloadFormat {
    static let versionKey = "v"
}

func exercisePositiveCompilation() throws {
    let v1 = ValidV1(text: "ok")
    let v2: ValidV2 = try v1.migrated()
    _ = v1.canMigrate(to: ValidV2.self)
    _ = ValidV2.canMigrate(fromVersion: .v1)
    try ValidV2.validateMigrationChain(scope: .from(.v1))
    try ValidV2.validateMigrationChain(scope: .range(from: .v1, through: .v2))
    try ValidV2.validateMigrationChain(scope: .excluding([]))
    _ = VersionedEnvelope(v2)
    _ = FlattenedVersionedPayload(v2)
    _ = UnkeyedVersionedPayload(v2)
    _ = VersionedPayload(v2, format: CustomKeyed.self)
    _ = VersionedPayload(v2, format: CustomFlat.self)
    _ = ValidVersion.earliest
    _ = ValidVersion.latest
    _ = try ValidV2.validateVersion(rawValue: 1)
}
