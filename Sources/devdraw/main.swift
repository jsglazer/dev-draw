import DevDrawCore
import DevDrawRender
import Foundation

// The devdraw command. It needs no window and no running app. It reads only the drawings it is given and writes only the output file it is given.

let usage = """
Usage: devdraw check FILE...
       devdraw render FILE -o OUTPUT [--page ID] [--scale NUMBER] [--transparent] [--whole-page]

check   Checks DevDraw drawings. Each problem is printed with the ID of the object and how to fix it.
        Exit code: 0 if every file is correct (warnings are allowed), 1 if a file has errors.

render  Draws one page to OUTPUT, whose name must end in .png, .jpg, .pdf or .svg. An existing file is replaced.
        --page         the ID of the page, or its number from 1. Without it, the first page is drawn.
        --scale        pixels per point in a PNG or JPEG, from 0.1 to 10. Without it, 2.
        --transparent  leaves out the white background. A JPEG always has one.
        --whole-page   shows the page's paper instead of cutting the picture to the drawing. The page needs a "paper" size.
        Layers with "print": false are left out.
        Problems in the drawing are printed, and it is drawn all the same if it can be read.
        Exit code: 0 if the output was written, 1 if not.

Exit code 2 means that the command was used wrongly.

"""

func printError(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

func misuse(_ text: String) -> Never {
    printError(text)
    exit(2)
}

func describe(_ issues: [DrawingIssue], in path: String) -> [String] {
    issues.map { "\(path): \($0.severity == .warning ? "warning" : "error"): \($0.text)" }
}

func read(_ path: String) throws -> [UInt8] { try Array(Data(contentsOf: URL(fileURLWithPath: path))) }

func check(_ paths: [String]) -> Bool {
    var allPass = true
    for path in paths {
        do {
            let issues = try DrawingChecker.check(read(path))
            describe(issues, in: path).forEach { print($0) }
            let passes = DrawingChecker.passes(issues)
            if passes { print("\(path): OK") }
            allPass = allPass && passes
        } catch {
            print("\(path): error: The file cannot be read. \(error.localizedDescription)")
            allPass = false
        }
    }
    return allPass
}

struct RenderArguments {
    var input = ""
    var output = ""
    var format = ExportFormat.png
    var page: String?
    var options = ExportOptions()

    init(_ arguments: [String]) {
        var rest = arguments[...], inputs: [String] = [], output: String?
        func value(of option: String) -> String {
            guard let value = rest.popFirst() else { misuse("\(option) needs a value.\n\n\(usage)") }
            return value
        }
        while let argument = rest.popFirst() {
            switch argument {
            case "-o", "--output": output = value(of: argument)
            case "--page": page = value(of: argument)
            case "--transparent", "--whole-page": setFlag(argument)
            case "--scale":
                guard let scale = Double(value(of: argument)), ExportOptions.scales.contains(scale) else { misuse("--scale must be a number from 0.1 to 10.") }
                options.scale = scale
            case _ where argument.hasPrefix("-"): misuse("Unknown option \(argument).\n\n\(usage)")
            default: inputs.append(argument)
            }
        }
        guard inputs.count == 1, let output else { misuse(usage) }
        guard let format = ExportFormat(fileExtension: (output as NSString).pathExtension) else {
            misuse("The name of the output must end in .png, .jpg, .pdf or .svg.")
        }
        (input, self.output, self.format) = (inputs[0], output, format)
    }

    private mutating func setFlag(_ name: String) {
        if name == "--transparent" { options.isTransparent = true } else { options.area = .page }
    }
}

@MainActor
func render(_ arguments: RenderArguments) -> Bool {
    do {
        let bytes = try read(arguments.input)
        describe(DrawingChecker.check(bytes), in: arguments.input).forEach(printError)
        guard let drawing = DrawingReader.read(bytes).drawing else { return false }
        let pages = drawing.pages
        var page = pages[0]
        if let wanted = arguments.page {
            let numbered = Int(wanted).flatMap { pages.indices.contains($0 - 1) ? pages[$0 - 1] : nil }
            guard let found = pages.first(where: { $0.id == wanted }) ?? numbered else {
                printError("\(arguments.input): error: There is no page \"\(wanted)\". The pages are \(pages.map { "\"\($0.id)\"" }.joined(separator: ", ")).")
                return false
            }
            page = found
        }
        let data = try DrawingExporter.data(for: page, drawing.variables, as: arguments.format, arguments.options)
        try data.write(to: URL(fileURLWithPath: arguments.output), options: .atomic)
        return true
    } catch {
        printError("\(arguments.input): error: \(error.localizedDescription)")
        return false
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "help", "--help", "-h":
    print(usage, terminator: "")
case "check" where arguments.count > 1:
    exit(check(Array(arguments.dropFirst())) ? 0 : 1)
case "render":
    exit(render(RenderArguments(Array(arguments.dropFirst()))) ? 0 : 1)
default:
    misuse(usage)
}
