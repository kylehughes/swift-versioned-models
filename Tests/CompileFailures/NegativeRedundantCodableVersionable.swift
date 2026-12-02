import VersionedModels

enum RedundantVersion: UInt, ModelVersion {
    case v1 = 1
}

struct AlreadyCodable: Codable {
    let value: Int
}

extension AlreadyCodable: CodableVersionable {
    static let version: RedundantVersion = .v1
}
