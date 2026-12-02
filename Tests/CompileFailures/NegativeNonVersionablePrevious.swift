import VersionedModels

enum BadPrevVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
}

struct BadPrevModel: Versionable {
    static let version: BadPrevVersion = .v2

    init(migratingFrom previous: String) {}
}
