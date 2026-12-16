@testable import DevDrawCore
import Testing

/// A disk that exists only in memory.
private struct FakeDataDisk: DataFileSystem {
    var files: [String: [UInt8]] = [:]
    var links: [String: String] = [:]
    var unreadable: Set<String> = []

    func realPath(of path: String) throws -> String {
        for (link, target) in links where path == link || path.hasPrefix(link + "/") { return target + path.dropFirst(link.count) }
        guard files[path] != nil || files.keys.contains(where: { $0.hasPrefix(path + "/") }) else { throw DataFileError.notFound }
        return path
    }

    func contents(of path: String) throws -> [UInt8] {
        guard !unreadable.contains(path), let bytes = files[path] else { throw DataFileError.unreadable }
        return bytes
    }
}

struct DataFileAccessTests {
    private let disk = FakeDataDisk(
        files: [
            "/home/work/data/a.csv": Array("x\n1".utf8), "/home/work/data/latin.csv": [0x78, 0x0A, 0xE9], "/home/secret/b.csv": Array("s\n1".utf8),
            "/home/work/data/note.txt": Array("t".utf8), "/home/work/data/off.csv": [1],
        ],
        links: ["/home/work/data/out.csv": "/home/secret/b.csv", "/home/work/data/trick.csv": "/home/work/data/note.txt", "/alias": "/home/work/data"],
        unreadable: ["/home/work/data/off.csv"],
    )
    private let folder = DataGrant(path: "/home/work/data", isFolder: true)
    private let drawing = "/home/work/drawings/d.devdraw"

    private func read(_ link: String, _ grants: [DataGrant], drawing: String? = "/home/work/drawings/d.devdraw") -> Result<String, DataFileError> {
        DataFileAccess(grants: grants, files: disk).text(of: link, for: drawing)
    }

    @Test func aFileInsideAGrantedFolderIsRead() {
        #expect(read("../data/a.csv", [folder]) == .success("x\n1"))
        #expect(read("../data/a.csv", [DataGrant(path: "/home/work/data/a.csv", isFolder: false)]) == .success("x\n1"))
        // The user picked the folder under another name.
        #expect(read("../data/a.csv", [DataGrant(path: "/alias", isFolder: true)]) == .success("x\n1"))
    }

    @Test("Everything else is refused with a reason", arguments: [
        ("../data/a.txt", DataFileError.notADataFile), ("../data/a", .notADataFile), ("/home/work/data/a.csv", .absolutePath), ("../data/none.csv", .notFound),
        ("../data/latin.csv", .notText), ("../data/off.csv", .unreadable), ("../../secret/b.csv", .notGranted),
        // Symbolic links that lead out of the folder, or to another kind of file.
        ("../data/out.csv", .notGranted), ("../data/trick.csv", .notADataFile),
        ("../data/../../secret/b.csv", .notGranted),
    ])
    func refused(link: String, error: DataFileError) { #expect(read(link, [folder]) == .failure(error)) }

    @Test func withoutAccessNothingIsRead() {
        #expect(read("../data/a.csv", []) == .failure(.notGranted))
        #expect(read("../data/a.csv", [DataGrant(path: "/home/work/dat", isFolder: true)]) == .failure(.notGranted))
        #expect(read("../data/a.csv", [DataGrant(path: "/home/work/data", isFolder: false)]) == .failure(.notGranted))
        #expect(read("../data/a.csv", [folder], drawing: nil) == .failure(.unsavedDrawing))
    }

    @Test func expiredAccessSaysSoUnlessAnotherCoversTheFile() {
        let expired = DataGrant(path: "/home/work/data", isFolder: true, isValid: false)
        #expect(read("../data/a.csv", [expired]) == .failure(.expiredAccess(name: "data")))
        #expect(read("../data/a.csv", [expired, folder]) == .success("x\n1"))
    }

    /// An unreachable file, expired access and a refused folder each leave the stored values visible and report the reason.
    @Test func everyFailureKeepsTheStoredValues() {
        let link = DataFixtures.link("m", "../data/a.csv", ["x": "7"])
        let expired = DataGrant(path: "/home/work/data", isFolder: true, isValid: false)
        for (path, grants) in [("../data/none.csv", [folder]), ("../data/a.csv", [expired]), ("../data/a.csv", [])] {
            var link = link
            link.path = path
            let reload = DataReload([link], texts: ["m": read(path, grants)])
            #expect(LabelVariables(reload.links).value(of: "m.x") == "7")
            #expect(reload.errors["m"]?.isEmpty == false)
        }
    }

    @Test func paths() {
        #expect(DataPath.relative("/a/b/c.csv", to: "/a/d/e") == "../../b/c.csv")
        #expect(DataPath.relative("/a/b/c.csv", to: "/a/b") == "c.csv")
        #expect(DataPath.relative("/a/b", to: "/a/b/c") == "../../b")
        #expect(DataPath.resolve("../../b/c.csv", in: "/a/d/e") == "/a/b/c.csv")
        #expect(DataPath.resolve("../../../../x.csv", in: "/a/b") == "/x.csv")
        #expect(DataPath.folder(of: "/a/b.devdraw") == "/a")
        #expect(DataPath.contains("/a", "/a/b/c") && !DataPath.contains("/a", "/ab") && !DataPath.contains("/a", "/a"))
    }
}
