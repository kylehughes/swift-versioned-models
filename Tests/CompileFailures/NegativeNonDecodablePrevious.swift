import VersionedModels

enum HalfDecodableVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

struct MemoryOnlyV1: Versionable {
    static let version: HalfDecodableVersion = .v1
}

struct DecodableV2: Decodable {
    let text: String
}

extension DecodableV2: DecodableVersionable {
    static let version: HalfDecodableVersion = .v2

    init(migratingFrom previous: MemoryOnlyV1) {
        text = "migrated"
    }
}
