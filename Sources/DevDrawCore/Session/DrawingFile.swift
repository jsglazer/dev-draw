import Foundation

/// The file behind a drawing. The app's version of this works inside a coordinated write; tests use one in memory.
public protocol DrawingFile {
    /// The bytes on disk, or nil if there is no file.
    func contents() throws -> [UInt8]?

    /// Replaces the file in one step, so that no reader ever sees half of it.
    ///
    /// - Parameter check: called with what is on disk as late as possible before the replacement. If it throws, the file is left alone.
    func replace(with bytes: [UInt8], check: ([UInt8]?) throws -> Void) throws
}

/// A place where a conflict copy can be saved.
public protocol ConflictCopyFolder {
    /// Saves a new file and returns where it is. Returns nil if a file with that name already exists, which must be left alone.
    func create(_ name: String, bytes: [UInt8]) throws -> URL?
}

/// The disk holds something other than what the app last read, so it was not overwritten.
public struct DiskChangedError: Error, Equatable {
    public let found: [UInt8]?
}

/// One save: what to write, and what must be on disk for that to be allowed.
public struct SaveRequest: Equatable, Sendable {
    enum Expectation: Equatable {
        case contents([UInt8])
        case noFile
        /// The user picked this destination in a save panel and agreed to replace what is there.
        case anything
    }

    public let bytes: [UInt8]
    let expected: Expectation
    let revision: Int

    /// Saves to disk unless the file there is not the one the app last read. This is the only way a drawing is ever written.
    /// On the app's side it runs inside a coordinated write, so the check and the replacement belong together.
    public func write(to file: some DrawingFile) throws {
        try file.replace(with: bytes) { found in
            let isExpected = switch expected {
            case let .contents(bytes): found == bytes
            case .noFile: found == nil
            case .anything: true
            }
            guard isExpected else { throw DiskChangedError(found: found) }
        }
    }
}

/// The version from disk that is put aside before the user's own version replaces it.
public struct ConflictCopy: Equatable, Sendable {
    /// Without the file extension.
    public let name: String
    public let bytes: [UInt8]

    /// Saves the copy in the first folder that accepts it, under a name that is still free there.
    public func save(in folders: [any ConflictCopyFolder]) throws -> URL {
        var failure: any Error = ConflictCopyError.noFolder
        for folder in folders {
            do {
                for attempt in 1 ... 100 {
                    let suffix = attempt == 1 ? "" : " \(attempt)"
                    if let location = try folder.create(name + suffix + ".devdraw", bytes: bytes) { return location }
                }
            } catch { failure = error }
        }
        throw failure
    }
}

public enum ConflictCopyError: Error { case noFolder }
