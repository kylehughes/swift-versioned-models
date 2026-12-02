import VersionedModels

enum AlphaVersion: UInt, ModelVersion {
    case v1 = 1
}

enum BetaVersion: UInt, ModelVersion {
    case v1 = 1
}

struct AlphaV1: Versionable {
    static let version: AlphaVersion = .v1
}

struct BetaV1: Versionable {
    static let version: BetaVersion = .v1
}

func illegalCrossFamilyCall() throws {
    _ = try BetaV1.migrate(from: AlphaV1())
}
