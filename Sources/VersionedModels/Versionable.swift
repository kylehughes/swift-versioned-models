/// A model participating in a format-agnostic, type-safe versioned migration chain.
///
/// The earliest model in a chain omits `Previous`, leaving it at the default `Never`.
/// Each subsequent model implements a synchronous ``init(migratingFrom:)`` accepting its immediate
/// predecessor, allowing Swift to infer `Previous` while enforcing at compile time that both types
/// belong to the same ``ModelVersion`` family. Class conformers must be `final`.
///
/// Because `Previous` defaults to `Never`, an `async` or mislabelled initializer silently leaves a model
/// as a root unless `typealias Previous = ...` is declared explicitly or ``validateMigrationChain(scope:)``
/// is called in tests.
///
/// `Versionable` does not require `Codable`. Layer ``DecodableVersionable`` and ``VersionedPayload``
/// (or ``VersionedEnvelope``) on top when you also need `Codable` persistence.
public protocol Versionable<Version> {
    /// The version identifier type shared by every model in this migration chain.
    associatedtype Version: ModelVersion

    /// The immediate predecessor model type in the migration chain, or `Never` for the earliest model.
    associatedtype Previous = Never

    /// The schema version represented by this model type.
    static var version: Version { get }

    /// Creates a new instance of this model by migrating from its immediate predecessor.
    ///
    /// - Parameter previous: An instance of the immediate predecessor model in the chain.
    /// - Throws: Any consumer-defined error when migration cannot succeed.
    init(migratingFrom previous: Previous) throws

    /// The predecessor model type, or `nil` for the earliest model.
    ///
    /// Library implementation detail. Do not implement or call directly.
    static var _previous: (any Versionable<Version>.Type)? { get }

    /// Migrates `source` forward through this model's chain while preserving `destination` for diagnostics.
    ///
    /// Library implementation detail. Do not implement or call directly.
    ///
    /// - Parameters:
    ///   - source: A model instance from the same ``ModelVersion`` family.
    ///   - destination: The version of the destination model requested by the caller.
    /// - Returns: A migrated instance of `Self`.
    /// - Throws: ``VersionMigrationError`` or any error thrown by an intermediate ``init(migratingFrom:)``.
    static func _migrate<Source>(from source: Source, to destination: Version) throws -> Self
    where Source: Versionable, Source.Version == Version
}

/// The set of declared versions that ``Versionable/validateMigrationChain(scope:)`` requires to be reachable.
public enum MigrationChainValidationScope<Version>: Equatable, Hashable, Sendable where Version: ModelVersion {
    /// Requires every case in `Version.allCases` to be reachable in the migration chain.
    case allVersions

    /// Requires every case in `Version.allCases` outside the associated set to be reachable.
    case excluding(Set<Version>)

    /// Requires every case in `Version.allCases` with a `rawValue` greater than or equal to the associated version
    /// to be reachable.
    case from(Version)

    /// Requires every case in `Version.allCases` whose `rawValue` falls between `earliest.rawValue` and
    /// `latest.rawValue` (inclusive) to be reachable.
    ///
    /// - Parameters:
    ///   - earliest: The lowest version required to be reachable.
    ///   - latest: The highest version required to be reachable.
    case range(from: Version, through: Version)

    /// Requires every case in `Version.allCases` with a `rawValue` less than or equal to the destination version
    /// to be reachable.
    case upToCurrentVersion
}

extension Versionable {
    /// The schema version of this instance, always equal to `Self.version`.
    @inlinable
    public var modelVersion: Version {
        Self.version
    }

    /// Returns whether ``migrate(from:)`` can route `source` through this model's chain.
    ///
    /// This check walks the chain by runtime model type without invoking any migration initializers.
    /// If the chain contains a non-ascending link before reaching `source`'s type, this method stops
    /// walking and returns `false`.
    ///
    /// - Parameter source: An existing model instance from the same ``ModelVersion`` family.
    /// - Returns: `true` if `source` matches this type or a reachable predecessor along strictly ascending links;
    ///   otherwise, `false`.
    @inlinable
    public static func canMigrate<Source>(from source: Source) -> Bool
    where Source: Versionable, Source.Version == Version {
        var current: any Versionable<Version>.Type = Self.self

        while true {
            if _isInstance(source, of: current) {
                return true
            }

            guard let previous = current._previous, previous.version.rawValue < current.version.rawValue else {
                return false
            }

            current = previous
        }
    }

    /// Returns whether this model or a reachable predecessor in its chain declares `sourceVersion`.
    ///
    /// Unlike ``canMigrate(from:)``, this checks by version number without requiring an instance of the
    /// source model type.
    ///
    /// - Parameter sourceVersion: The schema version to look for in the chain.
    /// - Returns: `true` if this model or a reachable predecessor along strictly ascending links declares
    ///   `sourceVersion`; otherwise, `false`.
    @inlinable
    public static func canMigrate(fromVersion sourceVersion: Version) -> Bool {
        guard sourceVersion.rawValue <= version.rawValue else {
            return false
        }

        var current: any Versionable<Version>.Type = Self.self

        while true {
            if current.version.rawValue == sourceVersion.rawValue {
                return true
            }

            guard let previous = current._previous, previous.version.rawValue < current.version.rawValue else {
                return false
            }

            current = previous
        }
    }

    /// Migrates an instance of any earlier or matching version in the same family up to `Self`.
    ///
    /// If `source` is already an instance of `Self`, it is returned directly without invoking
    /// ``init(migratingFrom:)``. Otherwise, each intermediate migration initializer runs in strictly
    /// ascending version order.
    ///
    /// - Parameter source: A model instance from the same ``ModelVersion`` family.
    /// - Returns: A migrated instance of `Self`.
    /// - Throws: ``VersionMigrationError/sourceHasHigherVersionThanDestination(source:destination:)`` if
    ///   `Source.version` is greater than `Self.version`,
    ///   ``VersionMigrationError/ineligibleForMigration(source:destination:)`` if `source` is not reachable in this
    ///   model's migration chain,
    ///   ``VersionMigrationError/invalidMigrationChain(version:previousVersion:)`` if an inspected link in the chain
    ///   is not strictly ascending, or any error thrown by an intermediate ``init(migratingFrom:)``.
    @inlinable
    public static func migrate<Source>(from source: Source) throws -> Self
    where Source: Versionable, Source.Version == Version {
        guard Source.version.rawValue <= version.rawValue else {
            throw VersionMigrationError.sourceHasHigherVersionThanDestination(
                source: Source.version,
                destination: version
            )
        }

        return try _migrate(from: source, to: version)
    }

    /// Returns the versions reachable in this model's migration chain in strictly ascending order.
    ///
    /// - Returns: An array containing each reachable version from the earliest linked model up to `Self.version`.
    /// - Throws: ``VersionMigrationError/invalidMigrationChain(version:previousVersion:)`` if any link in the
    ///   chain is not strictly ascending.
    @inlinable
    public static func reachableVersions() throws(VersionMigrationError<Version>) -> [Version] {
        var versions: [Version] = []
        versions.reserveCapacity(Version.allCases.count)
        versions.append(version)

        var current: any Versionable<Version>.Type = Self.self

        while let previous = current._previous {
            guard previous.version.rawValue < current.version.rawValue else {
                throw .invalidMigrationChain(
                    version: current.version,
                    previousVersion: previous.version
                )
            }

            versions.append(previous.version)
            current = previous
        }

        versions.reverse()

        return versions
    }

    /// Verifies that this model's migration chain is strictly ascending and covers all versions in `scope`.
    ///
    /// Call this helper from a unit test on your latest model type to catch unlinked or misordered versions
    /// whenever you add a case to your ``ModelVersion`` enum.
    ///
    /// - Parameter scope: Which declared versions in `Version.allCases` must be reachable. Defaults to `.allVersions`.
    /// - Throws: ``VersionMigrationError/invalidMigrationChain(version:previousVersion:)`` if any link is not
    ///   strictly ascending, or ``VersionMigrationError/incompleteMigrationChain(destination:missingVersions:)`` if
    ///   one or more expected versions are missing from the chain.
    @inlinable
    public static func validateMigrationChain(
        scope: MigrationChainValidationScope<Version> = .allVersions
    ) throws(VersionMigrationError<Version>) {
        let reachable = try reachableVersions()

        let missing = Version.allCases
            .filter { candidate in
                let isRequired =
                    switch scope {
                    case .allVersions:
                        true
                    case .excluding(let excluded):
                        !excluded.contains(candidate)
                    case .from(let earliest):
                        candidate.rawValue >= earliest.rawValue
                    case .range(let earliest, let latest):
                        candidate.rawValue >= earliest.rawValue && candidate.rawValue <= latest.rawValue
                    case .upToCurrentVersion:
                        candidate.rawValue <= version.rawValue
                    }

                return isRequired
                    && !reachable.contains { reachableVersion in
                        reachableVersion.rawValue == candidate.rawValue
                    }
            }
            .sorted { lhs, rhs in
                lhs.rawValue < rhs.rawValue
            }

        guard missing.isEmpty else {
            throw .incompleteMigrationChain(
                destination: version,
                missingVersions: missing
            )
        }
    }

    /// Returns whether this instance can migrate forward to `destinationType`.
    ///
    /// - Parameter destinationType: The target model type in the same ``ModelVersion`` family.
    /// - Returns: `true` if `destinationType.canMigrate(from: self)`; otherwise, `false`.
    @inlinable
    public func canMigrate<Destination>(to destinationType: Destination.Type) -> Bool
    where Destination: Versionable, Destination.Version == Version {
        destinationType.canMigrate(from: self)
    }

    /// Migrates this instance forward to `destinationType`.
    ///
    /// - Parameter destinationType: The target model type in the same ``ModelVersion`` family. Defaults to
    ///   `Destination.self` and may be omitted when inferred from context.
    /// - Returns: A migrated instance of `Destination`.
    /// - Throws: Any error thrown by ``migrate(from:)``.
    @inlinable
    public func migrated<Destination>(
        to destinationType: Destination.Type = Destination.self
    ) throws -> Destination where Destination: Versionable, Destination.Version == Version {
        try destinationType.migrate(from: self)
    }
}

@inlinable
func _isInstance<Source, Model>(_ source: Source, of _: Model.Type) -> Bool {
    source is Model
}

extension Versionable where Previous == Never {
    /// The predecessor model type, always `nil` for the earliest model in a chain.
    ///
    /// Library implementation detail.
    @inlinable
    public static var _previous: (any Versionable<Version>.Type)? {
        nil
    }

    /// Uncallable migration initializer synthesized for the earliest version in a chain.
    ///
    /// - Parameter previous: Uninhabited `Never` placeholder.
    @inlinable
    public init(migratingFrom previous: Never) {
        switch previous {}
    }

    /// Migrates `source` at the root of a chain by matching `Self`.
    ///
    /// Library implementation detail.
    ///
    /// - Parameters:
    ///   - source: A model instance from the same ``ModelVersion`` family.
    ///   - destination: The version of the destination model requested by the caller.
    /// - Returns: `source` cast to `Self`.
    /// - Throws: ``VersionMigrationError/ineligibleForMigration(source:destination:)`` if `source` is not `Self`.
    @inlinable
    public static func _migrate<Source>(from source: Source, to destination: Version) throws -> Self
    where Source: Versionable, Source.Version == Version {
        guard let matched = source as? Self else {
            throw VersionMigrationError.ineligibleForMigration(
                source: Source.version,
                destination: destination
            )
        }

        return matched
    }
}

extension Versionable where Previous: Versionable, Previous.Version == Version {
    /// The immediate predecessor model type in the migration chain.
    ///
    /// Library implementation detail.
    @inlinable
    public static var _previous: (any Versionable<Version>.Type)? {
        Previous.self
    }

    /// Migrates `source` forward step-by-step through `Previous` into `Self`.
    ///
    /// Library implementation detail.
    ///
    /// - Parameters:
    ///   - source: A model instance from the same ``ModelVersion`` family.
    ///   - destination: The version of the destination model requested by the caller.
    /// - Returns: A migrated instance of `Self`.
    /// - Throws: ``VersionMigrationError`` or any error thrown by an intermediate ``init(migratingFrom:)``.
    @inlinable
    public static func _migrate<Source>(from source: Source, to destination: Version) throws -> Self
    where Source: Versionable, Source.Version == Version {
        if let matched = source as? Self {
            return matched
        }

        guard Previous.version.rawValue < version.rawValue else {
            throw VersionMigrationError.invalidMigrationChain(
                version: version,
                previousVersion: Previous.version
            )
        }

        return try Self(migratingFrom: Previous._migrate(from: source, to: destination))
    }
}

extension Versionable {
    /// Unavailable fallback preventing conformances whose `Previous` is neither `Never` nor a same-family `Versionable`.
    ///
    /// Library implementation detail.
    @available(
        *,
        unavailable,
        message:
            "'Previous' must be a 'Versionable' model with the same 'Version' type; check the parameter of 'init(migratingFrom:)'"
    )
    @inlinable
    public static var _previous: (any Versionable<Version>.Type)? {
        nil
    }

    /// Unavailable fallback preventing conformances whose `Previous` is neither `Never` nor a same-family `Versionable`.
    ///
    /// Library implementation detail.
    ///
    /// - Parameters:
    ///   - source: A model instance from the same ``ModelVersion`` family.
    ///   - destination: The version of the destination model requested by the caller.
    /// - Returns: `source` cast to `Self`.
    /// - Throws: ``VersionMigrationError/ineligibleForMigration(source:destination:)`` if `source` is not `Self`.
    @available(
        *,
        unavailable,
        message:
            "'Previous' must be a 'Versionable' model with the same 'Version' type; check the parameter of 'init(migratingFrom:)'"
    )
    @inlinable
    public static func _migrate<Source>(from source: Source, to destination: Version) throws -> Self
    where Source: Versionable, Source.Version == Version {
        guard let matched = source as? Self else {
            throw VersionMigrationError.ineligibleForMigration(
                source: Source.version,
                destination: destination
            )
        }

        return matched
    }
}
