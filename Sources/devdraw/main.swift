import DevDrawRender
import Foundation

// The devdraw command. It needs no window and no running app, and it only reads the files it is given.

let usage = """
Usage: devdraw check FILE...

Checks DevDraw drawings. Each problem is printed with the ID of the object and how to fix it.
Exit code: 0 if every file is correct (warnings are allowed), 1 if a file has errors, 2 if the command was used wrongly.

"""

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data(text.utf8))
    exit(2)
}

let arguments = Array(CommandLine.arguments.dropFirst())
if ["help", "--help", "-h"].contains(arguments.first) {
    print(usage, terminator: "")
    exit(0)
}

guard arguments.first == "check", arguments.count > 1 else { fail(usage) }

var allPass = true
for path in arguments.dropFirst() {
    do {
        let issues = try DrawingChecker.check(Array(Data(contentsOf: URL(fileURLWithPath: path))))
        for issue in issues { print("\(path): \(issue.severity == .warning ? "warning" : "error"): \(issue.text)") }
        let passes = DrawingChecker.passes(issues)
        if passes { print("\(path): OK") }
        allPass = allPass && passes
    } catch {
        print("\(path): error: The file cannot be read. \(error.localizedDescription)")
        allPass = false
    }
}

exit(allPass ? 0 : 1)
