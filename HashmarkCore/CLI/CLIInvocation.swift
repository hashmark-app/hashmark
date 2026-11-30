import Foundation

/// What a `hashmark` command line asks for. Parsing is separate from running, so every form is
/// testable, and new subcommands (`--json` output, `hashmark mcp`) slot in as new cases.
///
///     hashmark [--wait] [<file|folder> ...]   open in Hashmark (no files and piped input, or "-":
///                                             the input opens as a new, untitled document)
///     hashmark cat [--color=auto|always|never] [--width N] [--front-matter] [<file> | -]
///                                             print the document, rendered for the terminal
///     hashmark --help | --version
public struct CLIInvocation: Equatable {
    public enum Command: Equatable {
        case open(OpenRequest)
        case cat(CatRequest)
        case help
        case version
    }

    public var command: Command

    public init(command: Command) { self.command = command }

    /// Parses the arguments after the program name. `standardInputIsTerminal` decides whether
    /// `hashmark` with no files reads piped input.
    public static func parse(_ arguments: [String], standardInputIsTerminal: Bool) throws -> CLIInvocation {
        var args = arguments[...]
        if args.first == "cat" {
            args.removeFirst()
            let options = args.prefix { $0 != "--" }
            if options.contains("-h") || options.contains("--help") { return CLIInvocation(command: .help) }
            return CLIInvocation(command: .cat(try CatRequest.parse(args, standardInputIsTerminal: standardInputIsTerminal)))
        }
        var request = OpenRequest()
        var optionsEnded = false
        while let arg = args.popFirst() {
            if !optionsEnded && arg.hasPrefix("-") && arg != "-" {
                switch arg {
                case "--": optionsEnded = true
                case "-w", "--wait": request.wait = true
                case "-h", "--help": return CLIInvocation(command: .help)
                case "-v", "--version": return CLIInvocation(command: .version)
                default: throw CLIError.unknownOption(arg)
                }
            } else if arg == "-" {
                request.readStandardInput = true
            } else {
                request.paths.append(arg)
            }
        }
        if request.paths.isEmpty && !standardInputIsTerminal { request.readStandardInput = true }
        if request.readStandardInput && !request.paths.isEmpty { throw CLIError.standardInputWithFiles }
        return CLIInvocation(command: .open(request))
    }
}

/// `hashmark [--wait] [files]`: open documents (or folders, or piped input) in the app.
public struct OpenRequest: Equatable {
    public var paths: [String] = []
    /// Open what's piped in as a new, untitled document.
    public var readStandardInput = false
    /// Return only once the opened documents' windows have closed (for `EDITOR`/`GIT_EDITOR`).
    public var wait = false

    public init(paths: [String] = [], readStandardInput: Bool = false, wait: Bool = false) {
        self.paths = paths
        self.readStandardInput = readStandardInput
        self.wait = wait
    }
}

/// `hashmark cat`: render a document for the terminal.
public struct CatRequest: Equatable {
    public enum Color: String, Equatable { case auto, always, never }

    /// nil: read standard input.
    public var path: String?
    public var color: Color = .auto
    /// Wrap at this many columns (nil: the terminal's width, or no wrapping when piped).
    public var width: Int?
    /// Show YAML front matter (hidden by default).
    public var frontMatter = false

    public init(path: String? = nil, color: Color = .auto, width: Int? = nil, frontMatter: Bool = false) {
        self.path = path
        self.color = color
        self.width = width
        self.frontMatter = frontMatter
    }

    static func parse(_ arguments: ArraySlice<String>, standardInputIsTerminal: Bool) throws -> CatRequest {
        var args = arguments
        var request = CatRequest()
        var paths: [String] = []
        var optionsEnded = false
        while let arg = args.popFirst() {
            guard !optionsEnded, arg.hasPrefix("-"), arg != "-" else {
                paths.append(arg)
                continue
            }
            let (name, inlineValue) = Self.split(arg)
            switch name {
            case "--": optionsEnded = true
            case "--color":
                let value = inlineValue ?? "always"
                guard let color = Color(rawValue: value) else { throw CLIError.invalidValue(option: "--color", value: value) }
                request.color = color
            case "--no-color": request.color = .never
            case "--front-matter": request.frontMatter = true
            case "--width":
                guard let value = inlineValue ?? args.popFirst() else { throw CLIError.missingValue("--width") }
                guard let width = Int(value), width >= 20 else { throw CLIError.invalidValue(option: "--width", value: value) }
                request.width = width
            default: throw CLIError.unknownOption(arg)
            }
        }
        guard paths.count <= 1 else { throw CLIError.tooManyFiles }
        if let path = paths.first, path != "-" {
            request.path = path
        } else if paths.isEmpty && standardInputIsTerminal {
            throw CLIError.catNeedsInput
        }
        return request
    }

    private static func split(_ arg: String) -> (String, String?) {
        guard arg.hasPrefix("--"), let equals = arg.firstIndex(of: "=") else { return (arg, nil) }
        return (String(arg[..<equals]), String(arg[arg.index(after: equals)...]))
    }
}

public enum CLIError: Error, Equatable, CustomStringConvertible {
    case unknownOption(String)
    case missingValue(String)
    case invalidValue(option: String, value: String)
    case tooManyFiles
    case standardInputWithFiles
    case catNeedsInput

    public var description: String {
        switch self {
        case .unknownOption(let option): return "unknown option \(option)"
        case .missingValue(let option): return "\(option) needs a value"
        case .invalidValue(let option, let value): return "invalid value for \(option): \(value)"
        case .tooManyFiles: return "cat prints one file at a time"
        case .standardInputWithFiles: return "can't open piped input and files together"
        case .catNeedsInput: return "cat needs a file (or piped input)"
        }
    }
}

public enum CLIHelp {
    public static let text = """
    Usage:
      hashmark [--wait] [<file|folder> ...]   Open in Hashmark
      command | hashmark [--wait]              Open piped input as a new document
      hashmark cat [options] [<file>]          Print a document, rendered for the terminal

    Options:
      -w, --wait                 Return when the opened windows close (for EDITOR and git)
      -h, --help                 Show this help
      -v, --version              Show the version

    cat options:
      --color[=auto|always|never]  Styled output (auto: when printing to a terminal and
                                   NO_COLOR isn't set)
      --no-color                   Same as --color=never
      --width N                    Wrap at N columns (default: the terminal's width;
                                   no wrapping when piped)
      --front-matter               Show YAML front matter (hidden by default)

    Examples:
      hashmark README.md
      hashmark .
      git config --global core.editor "hashmark --wait"
      curl -s https://example.com/notes.md | hashmark
      hashmark cat CHANGELOG.md | less -R
    """
}
