import Foundation
import VersionedModels

enum TimeIntervalSelectionVersion: UInt, ModelVersion {
    case v1 = 1
}

enum TimeIntervalSelection: Codable, Equatable, Hashable, Sendable {
    case builtIn(TimeInterval)
    case custom(TimeInterval)
}

extension TimeIntervalSelection: DecodableVersionable {
    static let version: TimeIntervalSelectionVersion = .v1
}

enum NoteVersion: UInt, ModelVersion {
    case v1 = 1
    case v2 = 2
    case v3 = 3
}

enum NoteMigrationError: Error, Equatable, Sendable {
    case emptyBody
}

struct NoteV1: Codable, Equatable, Hashable, Sendable {
    let text: String
}

extension NoteV1: DecodableVersionable {
    static let version: NoteVersion = .v1
}

struct NoteV2: Encodable, Equatable, Hashable, Sendable {
    let title: String
    let body: String
    let migrationLog: [String]

    init(title: String, body: String, migrationLog: [String] = []) {
        self.title = title
        self.body = body
        self.migrationLog = migrationLog
    }
}

extension NoteV2: Decodable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        migrationLog = try container.decodeIfPresent([String].self, forKey: .migrationLog) ?? []
    }
}

extension NoteV2: DecodableVersionable {
    static let version: NoteVersion = .v2

    init(migratingFrom previous: NoteV1) {
        title = "Untitled"
        body = previous.text
        migrationLog = ["v1->v2"]
    }
}

struct NoteV3: Encodable, Equatable, Hashable, Sendable {
    let title: String
    let body: String
    let tags: [String]
    let migrationLog: [String]

    init(title: String, body: String, tags: [String], migrationLog: [String] = []) {
        self.title = title
        self.body = body
        self.tags = tags
        self.migrationLog = migrationLog
    }
}

extension NoteV3: Decodable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        tags = try container.decode([String].self, forKey: .tags)
        migrationLog = try container.decodeIfPresent([String].self, forKey: .migrationLog) ?? []
    }
}

extension NoteV3: DecodableVersionable {
    static let version: NoteVersion = .v3

    init(migratingFrom previous: NoteV2) throws {
        guard !previous.body.isEmpty else {
            throw NoteMigrationError.emptyBody
        }

        title = previous.title
        body = previous.body
        tags = []
        migrationLog = previous.migrationLog + ["v2->v3"]
    }
}
