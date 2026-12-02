import VersionedModels

enum FamilyAVersion: UInt, ModelVersion {
    case v1 = 1
}

enum FamilyBVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

struct FamilyAV1: Versionable {
    static let version: FamilyAVersion = .v1
}

struct FamilyBV2: Versionable {
    static let version: FamilyBVersion = .v2

    init(migratingFrom previous: FamilyAV1) {}
}
