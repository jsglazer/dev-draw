@testable import DevDrawCore
import Foundation
import Testing

/// A disk in memory. Nothing in these tests touches the real one.
final class FakeDisk {
    struct Refused: Error {}

    var files: [String: [UInt8]] = [:]
    var lockedFolders: Set<String> = []
    /// Everything that was ever on disk, to prove that no version got lost.
    private(set) var written: [(name: String, bytes: [UInt8])] = []
    /// Runs once while a save is in progress, before the check.
    var duringSave: (() -> Void)?

    func put(_ name: String, _ bytes: [UInt8]) {
        files[name] = bytes
        written.append((name, bytes))
    }
}

struct FakeFile: DrawingFile {
    let disk: FakeDisk
    let name: String

    func contents() -> [UInt8]? { disk.files[name] }

    func replace(with bytes: [UInt8], check: ([UInt8]?) throws -> Void) throws {
        disk.duringSave?()
        disk.duringSave = nil
        try check(disk.files[name])
        disk.put(name, bytes)
    }
}

struct FakeFolder: ConflictCopyFolder {
    let disk: FakeDisk
    let path: String

    func create(_ name: String, bytes: [UInt8]) throws -> URL? {
        if disk.lockedFolders.contains(path) { throw FakeDisk.Refused() }
        guard disk.files["\(path)/\(name)"] == nil else { return nil }
        disk.put("\(path)/\(name)", bytes)
        return URL(filePath: "/\(path)/\(name)")
    }
}

/// Does what the app's document classes do, against the fake disk: the watcher looks at the file, and saves go through `SaveRequest`.
final class Harness {
    let disk = FakeDisk()
    var name = "dir/drawing.devdraw"
    var session: DrawingSession
    private var typed = 0

    static func version(_ text: String, x: Int = 0) -> [UInt8] {
        let drawing = DrawingReader.read(Make.file(Make.box("a", "\"text\": \"\(text)\"").replacing("\"x\": 0", with: "\"x\": \(x)"))).drawing
        return drawing.map(DrawingWriter.write) ?? []
    }

    init(_ bytes: [UInt8] = Harness.version("start")) throws {
        disk.put(name, bytes)
        session = try DrawingSession(bytes)
    }

    var file: FakeFile { FakeFile(disk: disk, name: name) }
    var text: String? { session.drawing.shape("a")?.label.text }

    func type(_ text: String) throws {
        var shape = try #require(session.drawing.shape("a"))
        shape.label.text = text
        typed += 1
        try session.perform([.update(.shape(shape))], mergeKey: "\(typed)")
    }

    /// What the watcher does when it is told that something happened.
    @discardableResult
    func look(isTyping: Bool = false) -> DrawingSession.DiskOutcome {
        let ticket = session.beginDiskRead()
        return session.endDiskRead(file.contents().map(DrawingSession.DiskState.contents) ?? .missing, ticket: ticket, isTyping: isTyping)
    }

    // Expectations cannot call mutating methods, so these do.
    func begin() -> SaveRequest? { session.beginSave(.inPlace) }
    func endRead(_ state: DrawingSession.DiskState, ticket: DrawingSession.ReadTicket, isTyping: Bool) -> DrawingSession.DiskOutcome {
        session.endDiskRead(state, ticket: ticket, isTyping: isTyping)
    }

    /// Returns false if the save was blocked or refused.
    @discardableResult
    func save() -> Bool {
        guard let request = session.beginSave(.inPlace) else { return false }
        do { try request.write(to: file) } catch {
            session.endSave(request, error: error)
            return false
        }
        session.endSave(request)
        return true
    }

    func keepMine(folders: [String] = ["dir", "documents"]) throws {
        let copy = try #require(session.conflictCopy(of: "drawing", time: "2026-12-16 14.03.22"))
        _ = try copy.save(in: folders.map { FakeFolder(disk: disk, path: $0) })
        session.didSave(copy)
        save()
    }

    func everExisted(_ bytes: [UInt8]) -> Bool { disk.files.values.contains(bytes) }
}
