/// Errors thrown while validating the version metadata of a ``VersionedPayload`` during decoding.
///
/// Payloads carry raw `UInt` version numbers because an incoming file written by a newer
/// or incompatible binary may contain a version number not present in the current ``ModelVersion`` enum.
public enum VersionedPayloadDecodingError: Error, Equatable, Hashable, Sendable {
    /// The encoded payload's version number is greater than the destination model's version.
    ///
    /// - Parameters:
    ///   - source: The raw version number read from the payload.
    ///   - destination: The raw version number of the destination model.
    case sourceHasHigherVersionThanDestination(source: UInt, destination: UInt)

    /// The encoded payload's version number is less than or equal to the destination version
    /// but does not match any case of the destination's ``ModelVersion`` type.
    ///
    /// The associated `UInt` value carries the unrecognized raw version number read from the payload.
    case versionUnknown(UInt)

    /// Creates a ``sourceHasHigherVersionThanDestination(source:destination:)-enum.case`` error from typed versions.
    ///
    /// - Parameters:
    ///   - source: The higher source version.
    ///   - destination: The lower destination version.
    /// - Returns: A ``VersionedPayloadDecodingError`` carrying the raw values of `source` and `destination`.
    @inlinable
    public static func sourceHasHigherVersionThanDestination<Version>(
        source: Version,
        destination: Version
    ) -> Self where Version: ModelVersion {
        .sourceHasHigherVersionThanDestination(
            source: source.rawValue,
            destination: destination.rawValue
        )
    }
}

extension VersionedPayloadDecodingError: CustomDebugStringConvertible {
    /// A debug representation naming the error case and raw version values.
    public var debugDescription: String {
        switch self {
        case .sourceHasHigherVersionThanDestination(let source, let destination):
            "VersionedPayloadDecodingError.sourceHasHigherVersionThanDestination(source: \(source), destination: \(destination))"
        case .versionUnknown(let rawValue):
            "VersionedPayloadDecodingError.versionUnknown(\(rawValue))"
        }
    }
}

extension VersionedPayloadDecodingError: CustomStringConvertible {
    /// A human-readable description of the payload decoding failure.
    public var description: String {
        switch self {
        case .sourceHasHigherVersionThanDestination(let source, let destination):
            "Cannot decode version \(source) into destination version \(destination)."
        case .versionUnknown(let rawValue):
            "Encoded version \(rawValue) is not a known version."
        }
    }
}
