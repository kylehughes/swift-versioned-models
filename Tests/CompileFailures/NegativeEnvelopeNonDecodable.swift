import VersionedModels

enum MemoryVersion: UInt, ModelVersion {
    case v1 = 1
}

struct MemoryModel: Versionable {
    static let version: MemoryVersion = .v1
}

func requireDecodable<T>(_: T.Type) where T: Decodable {}
func requireEncodable<T>(_: T.Type) where T: Encodable {}

func illegalEnvelopeCoding() {
    requireDecodable(VersionedEnvelope<MemoryModel>.self)
    requireEncodable(VersionedEnvelope<MemoryModel>.self)
}
