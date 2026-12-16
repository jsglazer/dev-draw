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

        @Test func missingFilesAndWrongUseFail() throws {
            #expect(try run(["check", "/nonexistent/file.devdraw"]).exitCode == 1)
            for arguments in [[], ["check"], ["render", "x"]] {
                let result = try run(arguments)
                #expect(result.exitCode == 2 && result.output.contains("Usage"))
            }
            #expect(try run(["--help"]).exitCode == 0)
        }
    }
#endif
