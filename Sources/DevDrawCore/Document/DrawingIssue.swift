/// Something wrong with a drawing file.
public struct DrawingIssue: Equatable, Sendable {
    public enum Severity: Equatable, Sendable {
        /// The app refuses the file, because it cannot be read safely.
        case unreadable
        /// The checker fails the file, but the app still opens it.
        case error
        case warning
    }

    public let severity: Severity
    /// The page or object with the problem.
    public let objectID: String?
    public internal(set) var line: Int?
    /// What is wrong and how to fix it.
    public let message: String

    public init(_ severity: Severity, objectID: String? = nil, line: Int? = nil, _ message: String) {
        self.severity = severity
        self.objectID = objectID
        self.line = line
        self.message = message
    }

    /// Such as `line 12, "ols": The fill must be …`.
    public var text: String {
        let place = [line.map { "line \($0)" }, objectID.map { "\"\($0)\"" }].compactMap(\.self).joined(separator: ", ")
        return place.isEmpty ? message : place + ": " + message
    }
}
