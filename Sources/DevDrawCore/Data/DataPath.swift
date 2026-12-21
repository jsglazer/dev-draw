/// Paths of data files relative to the folder of the drawing.
public enum DataPath {
    public static func folder(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/"), slash != path.startIndex else { return "/" }
        return String(path[..<slash])
    }

    static func fileExtension(of path: String) -> String {
        let name = path.split(separator: "/").last ?? ""
        return name.lastIndex(of: ".").map { name[name.index(after: $0)...].lowercased() } ?? ""
    }

    public static func fileName(of path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }

    static func isAbsolute(_ path: String) -> Bool { path.hasPrefix("/") }

    private static func parts(_ path: String) -> [Substring] {
        var result: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { _ = result.popLast() } else { result.append(part) }
        }
        return result
    }

    public static func resolve(_ path: String, in folder: String) -> String { "/" + parts(folder + "/" + path).joined(separator: "/") }

    public static func relative(_ path: String, to folder: String) -> String {
        let from = parts(folder), to = parts(path)
        let same = zip(from, to.dropLast()).prefix { $0 == $1 }.count
        return (from.dropFirst(same).map { _ in ".." } + to.dropFirst(same)).joined(separator: "/")
    }

    /// Whether a file is inside a folder, however deep.
    static func contains(_ folder: String, _ path: String) -> Bool {
        let folder = parts(folder), path = parts(path)
        return path.count > folder.count && path.starts(with: folder)
    }

    public static func isSame(_ one: String, _ other: String) -> Bool { parts(one) == parts(other) }
}
