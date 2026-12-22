/// Why a linked data file could not be read.
public enum DataFileError: Error, Equatable, Sendable {
    case notADataFile
    case absolutePath
    /// The drawing is not saved yet, so a path relative to it means nothing.
    case unsavedDrawing
    case notGranted
    /// The user once gave access to this folder or file, but the system no longer finds it or no longer accepts the permission.
    case expiredAccess(name: String)
    case notFound
    case unreadable
    case notText
    case tooLarge

    public var message: String {
        switch self {
        case .notADataFile: "Only .csv, .json and .jsonc files can be linked."
        case .absolutePath: "The path of a linked file must be relative to the drawing."
        case .unsavedDrawing: "Save the drawing first. Links are stored relative to its folder."
        case .notGranted: "DevDraw has no access to this file on this device. Give it access to the folder, or choose the file again."
        case let .expiredAccess(name): "\"\(name)\" was moved or deleted, or access to it has expired. Choose it again."
        case .notFound: "The file was not found."
        case .unreadable: "The file cannot be read now."
        case .notText: "The file is not UTF-8 text."
        case .tooLarge: "The file is larger than \(DataFileAccess.maxSize / 1_048_576) MB."
        }
    }

    /// Whether choosing the file again would help.
    public var isAboutAccess: Bool {
        switch self {
        case .notGranted, .expiredAccess: true
        default: false
        }
    }

    var asDataError: DataError { DataError(message) }
}

/// A folder or file that the user has chosen on this device.
public struct DataGrant: Equatable, Sendable {
    public let path: String
    public let isFolder: Bool
    /// False if the system no longer accepts the saved permission.
    public let isValid: Bool

    public init(path: String, isFolder: Bool, isValid: Bool = true) {
        self.path = path
        self.isFolder = isFolder
        self.isValid = isValid
    }

    func covers(_ file: String) -> Bool { isFolder ? DataPath.contains(path, file) : DataPath.isSame(path, file) }
}

/// The disk, as far as reading linked files needs it.
public protocol DataFileSystem: Sendable {
    /// The path with every symbolic link followed. Throws `DataFileError.notFound` if there is nothing.
    func realPath(of path: String) throws -> String
    func contents(of path: String) throws -> [UInt8]
}

/// Decides which linked files may be read. A drawing can come from anyone, so a path in it is never reason enough: the file must be a .csv, .json
/// or .jsonc file that the user has given access to, and so must be whatever a symbolic link leads to.
public struct DataFileAccess: Sendable {
    /// Largest file that is read, in bytes.
    public static let maxSize = DrawingLimits.maxFileSize

    private let grants: [DataGrant]
    private let files: any DataFileSystem

    public init(grants: [DataGrant], files: any DataFileSystem) {
        self.grants = grants
        self.files = files
    }

    /// Reads a linked file.
    /// - Parameter drawing: the path of the drawing, or nil if it is not saved yet.
    public func text(of link: String, for drawing: String?) -> Result<String, DataFileError> {
        do {
            guard !DataPath.isAbsolute(link) else { throw DataFileError.absolutePath }
            try checkType(link)
            guard let drawing else { throw DataFileError.unsavedDrawing }
            let path = DataPath.resolve(link, in: DataPath.folder(of: drawing))
            try checkAccess(path)
            // Reads the target itself, so a link that is changed after this point is not followed.
            let target = try files.realPath(of: path)
            try checkType(target)
            try checkAccess(target)
            let bytes = try files.contents(of: target)
            guard bytes.count <= Self.maxSize else { throw DataFileError.tooLarge }
            guard let text = String(validating: bytes, as: UTF8.self) else { throw DataFileError.notText }
            return .success(text)
        } catch { return .failure(error as? DataFileError ?? .unreadable) }
    }

    private func checkType(_ path: String) throws {
        guard DataSource.extensions.contains(DataPath.fileExtension(of: path)) else { throw DataFileError.notADataFile }
    }

    private func checkAccess(_ path: String) throws {
        let found = grants.filter { grant in
            grant.covers(path) || (try? files.realPath(of: grant.path)).map { DataGrant(path: $0, isFolder: grant.isFolder).covers(path) } == true
        }
        if found.contains(where: \.isValid) { return }
        throw found.first.map { .expiredAccess(name: DataPath.fileName(of: $0.path)) } ?? DataFileError.notGranted
    }
}
