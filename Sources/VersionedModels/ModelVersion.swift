/// A monotonically ordered schema version identifier for a family of versioned models.
///
/// Conform a `UInt`-backed `enum` to `ModelVersion` so every model in a migration chain shares a single
/// compile-time version family. Numeric raw values determine migration order and serve as the wire representation
/// inside ``VersionedPayload``.
///
/// ```swift
/// enum NoteVersion: UInt, ModelVersion {
///     case v1 = 1
///     case v2 = 2
///     case v3 = 3
/// }
/// ```
public protocol ModelVersion: CaseIterable, Codable, Comparable, Hashable, Identifiable, RawRepresentable, Sendable
where RawValue == UInt {}

extension ModelVersion {
    /// The declared version with the smallest `rawValue`, or `nil` if `allCases` is empty.
    ///
    /// This inspects the cases declared on the `ModelVersion` type, not any specific model's active
    /// migration chain.
    ///
    /// - Complexity: O(*n*), where *n* is `allCases.count`.
    @inlinable
    public static var earliest: Self? {
        allCases.min { lhs, rhs in
            lhs.rawValue < rhs.rawValue
        }
    }

    /// The declared version with the largest `rawValue`, or `nil` if `allCases` is empty.
    ///
    /// This inspects the cases declared on the `ModelVersion` type, not any specific model's active
    /// migration chain.
    ///
    /// - Complexity: O(*n*), where *n* is `allCases.count`.
    @inlinable
    public static var latest: Self? {
        allCases.max { lhs, rhs in
            lhs.rawValue < rhs.rawValue
        }
    }

    /// A stable identity equal to the version itself.
    @inlinable
    public var id: Self {
        self
    }

    /// Compares two versions by their underlying `rawValue`.
    ///
    /// - Parameters:
    ///   - lhs: A version to compare.
    ///   - rhs: Another version to compare.
    /// - Returns: `true` if `lhs.rawValue` is less than `rhs.rawValue`; otherwise, `false`.
    @inlinable
    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
