#if os(macOS)
    import Foundation
    import Testing

    private final class BundleMarker {}

    /// Runs the built `devdraw` command the way a script would.
    struct CommandTests {
        private static let box = #"{"id": "a", "type": "rectangle", "x": 0, "y": 0, "width": 100, "height": 50, "text": "$TEXT$"}"#

        private func drawing(text: String) -> String {
            #"{"format": "devdraw", "version": 1, "pages": [{"id": "p", "objects": [\#(Self.box.replacing("$TEXT$", with: text))]}]}"#
        }

        /// The command is built next to the test bundle.
        private func run(_ arguments: [String], in folder: URL? = nil) throws -> (output: String, exitCode: Int32) {
            let process = Process()
            process.executableURL = Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent().appending(path: "devdraw")
            process.arguments = arguments
            process.currentDirectoryURL = folder
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            return (String(decoding: output, as: UTF8.self), process.terminationStatus)
        }

        private func withFiles(_ files: [String: String], _ body: (URL) throws -> Void) throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: "devdraw-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            for (name, text) in files { try Data(text.utf8).write(to: folder.appending(path: name)) }
            try body(folder)
            #expect(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)) == Set(files.keys), "checking writes nothing")
        }

        @Test func aCorrectFilePasses() throws {
            try withFiles(["good.devdraw": drawing(text: #"$\\frac{a}{b}$"#)]) { folder in
                let result = try run(["check", "good.devdraw"], in: folder)
                #expect(result.output == "good.devdraw: OK\n")
                #expect(result.exitCode == 0)
            }
        }

        /// A data file next to the drawing that could not even be read shows that it is not opened.
        @Test func storedValuesAreDrawnAndDataFilesNeverOpened() throws {
            let data = #""data": [{"alias": "m", "path": "values.json", "values": {"n": "5"}}], "pages""#
            let linked = drawing(text: "$x + %m.n%$").replacing("\"pages\"", with: data)
            try withFiles(["linked.devdraw": linked, "typed.devdraw": drawing(text: "$x + 5$"), "values.json": "{\"n\": 6}"]) { folder in
                try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.appending(path: "values.json").path)
                #expect(try run(["check", "linked.devdraw"], in: folder).output == "linked.devdraw: OK\n")
                let pictures = try ["linked", "typed"].map { name in
                    let picture = folder.appending(path: name + ".svg")
                    let result = try run(["render", name + ".devdraw", "-o", name + ".svg"], in: folder)
                    #expect(result.output.isEmpty && result.exitCode == 0)
                    defer { try? FileManager.default.removeItem(at: picture) }
                    return try Data(contentsOf: picture)
                }
                #expect(pictures[0] == pictures[1])
            }
        }

        @Test func aDamagedFileFailsAndNamesTheObject() throws {
            try withFiles(["good.devdraw": drawing(text: "x"), "bad.devdraw": drawing(text: #"$\beta$"#)]) { folder in
                let result = try run(["check", "bad.devdraw", "good.devdraw"], in: folder)
                #expect(result.output.contains(#"bad.devdraw: error: line 1, "a": "#) && result.output.contains(#"write \\beta"#))
                #expect(result.output.contains("good.devdraw: OK"))
                #expect(result.exitCode == 1)
            }
        }

        @Test func warningsPass() throws {
            try withFiles(["wide.devdraw": drawing(text: "$a+b+c+d+e+f+g+h+i+j+k+l+m$")]) { folder in
                let result = try run(["check", "wide.devdraw"], in: folder)
                #expect(result.output.contains("warning") && result.output.contains("OK"))
                #expect(result.exitCode == 0)
            }
        }

        @Test func renderingWritesOnlyTheOutput() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: "devdraw-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let source = Data(drawing(text: #"$x$ and $\\frac{a}{b$"#).utf8)
            try source.write(to: folder.appending(path: "in.devdraw"))
            for (name, start) in [("a.png", [0x89, 0x50]), ("b.pdf", [0x25, 0x50]), ("c.SVG", [0x3C, 0x73])] as [(String, [UInt8])] {
                let result = try run(["render", "in.devdraw", "-o", name, "--page", "1", "--transparent", "--scale", "1"], in: folder)
                #expect(result.exitCode == 0 && result.output.contains("cannot be typeset"), "a bad equation is reported and drawn as its source")
                #expect(try Array(Data(contentsOf: folder.appending(path: name)).prefix(2)) == start)
            }
            for (arguments, code) in [
                (["render", "in.devdraw", "-o", "x.gif"], 2), (["render", "in.devdraw", "-o", "x.png", "--scale", "99"], 2),
                (["render", "in.devdraw", "-o", "x.png", "--page", "nowhere"], 1), (["render", "missing.devdraw", "-o", "x.png"], 1),
                (["render", "in.devdraw", "-o", "no-folder/x.png"], 1),
            ] as [([String], Int32)] { #expect(try run(arguments, in: folder).exitCode == code, "\(arguments)") }
            #expect(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)) == ["in.devdraw", "a.png", "b.pdf", "c.SVG"])
            #expect(try Data(contentsOf: folder.appending(path: "in.devdraw")) == source)
        }

        @Test func missingFilesAndWrongUseFail() throws {
            #expect(try run(["check", "/nonexistent/file.devdraw"]).exitCode == 1)
            for arguments in [[], ["check"], ["render", "x"], ["render", "x", "-o"], ["render", "x", "y", "-o", "z.png"], ["render", "x", "--wide"]] {
                let result = try run(arguments)
                #expect(result.exitCode == 2 && result.output.contains("Usage"))
            }
            #expect(try run(["--help"]).exitCode == 0)
        }
    }
#endif
