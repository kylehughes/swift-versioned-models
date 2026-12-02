/// Errors thrown while migrating between versions or validating a migration chain.
public enum VersionMigrationError<Version>: Error, Equatable, Hashable, Sendable where Version: ModelVersion {
    /// One or more expected versions declared in `Version.allCases` are unreachable from `destination`.
    ///
    /// - Parameters:
    ///   - destination: The destination version whose migration chain was validated.
    ///   - missingVersions: The expected versions absent from the chain, sorted in ascending order.
    case incompleteMigrationChain(destination: Version, missingVersions: [Version])

    /// A known version less than or equal to `destination` cannot be migrated to `destination`.
    ///
    /// The library throws this error when `source` is not present in `destination`'s migration chain
    /// (for example, a retired version). Consumer migration initializers may also throw it to reject
    /// specific instances.
    ///
    /// - Parameters:
    ///   - source: The source version that could not be migrated.
    ///   - destination: The target destination version.
    case ineligibleForMigration(source: Version, destination: Version)

    /// A model's migration chain violates strict ascending order (`Previous.version.rawValue < Self.version.rawValue`).
    ///
    /// This indicates a misconfigured chain such as a self-loop, cycle, duplicate version across types,
    /// or reversed version link.
    ///
    /// - Parameters:
    ///   - version: The version of the model declaring the invalid predecessor link.
    ///   - previousVersion: The version of its declared `Previous` type.
    case invalidMigrationChain(version: Version, previousVersion: Version)

    /// The source version is greater than the destination version.
    ///
    /// - Parameters:
    ///   - source: The higher source version.
    ///   - destination: The lower destination version.
    case sourceHasHigherVersionThanDestination(source: Version, destination: Version)
}

extension VersionMigrationError: CustomDebugStringConvertible {
    /// A debug representation naming the error type, case, and associated version values.
    @inlinable
    public var debugDescription: String {
        _debugDescribeVersionMigrationError(self)
    }
}

extension VersionMigrationError: CustomStringConvertible {
    /// A human-readable description of the migration failure.
    @inlinable
    public var description: String {
        _describeVersionMigrationError(self)
    }
}

@usableFromInline
func _debugDescribeVersionMigrationError<Version>(
    _ error: VersionMigrationError<Version>
) -> String where Version: ModelVersion {
    switch error {
    case .incompleteMigrationChain(let destination, let missingVersions):
        let formatted =
            missingVersions
            .map { missingVersion in
                ".\(missingVersion)"
            }
            .joined(separator: ", ")

        return """
            VersionMigrationError<\(Version.self)>.incompleteMigrationChain(\
            destination: .\(destination), missingVersions: [\(formatted)])
            """
    case .ineligibleForMigration(let source, let destination):
        return """
            VersionMigrationError<\(Version.self)>.ineligibleForMigration(\
            source: .\(source), destination: .\(destination))
            """
    case .invalidMigrationChain(let version, let previousVersion):
        return """
            VersionMigrationError<\(Version.self)>.invalidMigrationChain(\
            version: .\(version), previousVersion: .\(previousVersion))
            """
    case .sourceHasHigherVersionThanDestination(let source, let destination):
        return """
            VersionMigrationError<\(Version.self)>.sourceHasHigherVersionThanDestination(\
            source: .\(source), destination: .\(destination))
            """
    }
}

@usableFromInline
func _describeVersionMigrationError<Version>(
    _ error: VersionMigrationError<Version>
) -> String where Version: ModelVersion {
    switch error {
    case .incompleteMigrationChain(let destination, let missingVersions):
        let formatted =
            missingVersions
            .map(_formatModelVersion)
            .joined(separator: ", ")

        return "Migration chain for \(_formatModelVersion(destination)) is missing versions: [\(formatted)]."
    case .ineligibleForMigration(let source, let destination):
        return "\(_formatModelVersion(source)) is ineligible for migration to \(_formatModelVersion(destination))."
    case .invalidMigrationChain(let version, let previousVersion):
        return """
            Invalid migration chain: \(_formatModelVersion(version)) cannot migrate from previous version \
            \(_formatModelVersion(previousVersion)).
            """
    case .sourceHasHigherVersionThanDestination(let source, let destination):
        return """
            Cannot migrate \(_formatModelVersion(source)) into older destination \
            \(_formatModelVersion(destination)).
            """
    }
}

private func _formatModelVersion<Version>(_ version: Version) -> String where Version: ModelVersion {
    "\(Version.self).\(version) (\(version.rawValue))"
}
