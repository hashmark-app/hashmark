import Foundation
import HashmarkCore

/// What the Vim engine needs from the text view it drives.
protocol VimHost: AnyObject {
    var vimText: NSString { get }
    var vimSelection: NSRange { get set }
    /// Replaces text as one undoable edit.
    func vimReplace(_ range: NSRange, with text: String)
    /// Performs an insert-mode key while replaying a `.` repeat.
    func vimInsertTyped(_ key: Character)
    func vimUndo()
    func vimRedo()
    func vimBeginInsertSession()
    func vimStateDidChange()
    func vimExecute(_ command: VimExCommand)
    func vimVisibleLineCount() -> Int
    func vimScroll(_ position: VimScrollPosition)
}

enum VimExCommand: Equatable { case write, quit(force: Bool), writeQuit }
enum VimScrollPosition { case center, top, bottom }

enum VimKeys {
    static let escape: Character = "\u{1B}"
    static let enter: Character = "\r"
    static let backspace: Character = "\u{7F}"
    static let tab: Character = "\t"
    static let ctrlR: Character = "\u{12}"
    static let ctrlD: Character = "\u{04}"
    static let ctrlU: Character = "\u{15}"
    static let ctrlF: Character = "\u{06}"
    static let ctrlB: Character = "\u{02}"
}

/// A Vim keybinding engine (normal / insert / visual / visual-line / command-line modes).
///
/// It is independent of AppKit: it reads text and selection from a `VimHost`
/// and edits only through `vimReplace`, so every change is undoable.
final class VimEngine {
    enum Mode: Equatable { case normal, insert, visual, visualLine, command(Character) }

    struct Register: Equatable { var text = ""; var linewise = false }

    weak var host: VimHost?
    private(set) var mode: Mode = .normal
    private(set) var pending: [Character] = []
    private(set) var commandText = ""
    private(set) var message: String?
    private(set) var register = Register()

    private var anchor = 0
    private var head = 0
    private var desiredColumn: Int?
    private var lastFind: (char: Character, forward: Bool, till: Bool)?
    private var lastSearch: (pattern: String, forward: Bool)?
    private var lastChange: [Character] = []
    private var recording: [Character]?
    private var replaying = false

    init(host: VimHost) {
        self.host = host
    }

    // MARK: Status

    var isVisual: Bool { mode == .visual || mode == .visualLine }
    var usesBlockCursor: Bool { mode == .normal }

    /// Vim's own status text, localized. Unit tests that compare the English forms run in English.
    private static func modeLabel(_ key: String.LocalizationValue) -> String {
        widen(String(localized: key, bundle: .main))
    }

    private static func modeFormat(_ key: String.LocalizationValue, _ arguments: CVarArg...) -> String {
        widen(String(format: String(localized: key, bundle: .main), locale: .current, arguments: arguments))
    }

    private static func widen(_ value: String) -> String {
        guard ProcessInfo.processInfo.environment["HASHMARK_PSEUDO_LOCALE"] == "1", !value.isEmpty else { return value }
        return "⟦\(value)\(value)⟧"
    }

    var statusLine: String {
        if case .command(let prefix) = mode { return String(prefix) + commandText }
        if let message { return message }
        let label: String
        switch mode {
        case .insert: label = Self.modeLabel("-- INSERT --")
        case .visual: label = Self.modeLabel("-- VISUAL --")
        case .visualLine: label = Self.modeLabel("-- VISUAL LINE --")
        default: label = Self.modeLabel("-- NORMAL --")
        }
        return pending.isEmpty ? label : label + "   " + String(pending)
    }

    // MARK: Input

    /// Feeds one key. Returns false when the key should be handled by the text
    /// view itself (ordinary typing in insert mode).
    @discardableResult
    func handle(_ key: Character) -> Bool {
        message = nil
        defer { host?.vimStateDidChange() }
        switch mode {
        case .insert:
            if key == VimKeys.escape { exitInsert(); return true }
            if replaying { host?.vimInsertTyped(key); return true }
            recording?.append(key)
            return false
        case .command(let prefix):
            handleCommandLine(key, prefix: prefix)
            return true
        default:
            pending.append(key)
            switch parse(pending) {
            case .more:
                return true
            case .invalid:
                pending = []
                return true
            case .done(let command, let count):
                let keys = pending
                pending = []
                execute(command, count: count, keys: keys)
                return true
            }
        }
    }

    /// Cursor keys / clicks in insert mode: the change can no longer be repeated with `.`.
    func insertModeNavigation() {
        recording = nil
    }

    /// The user changed the selection directly (mouse, find bar…).
    func selectionChangedExternally(_ range: NSRange) {
        switch mode {
        case .normal where range.length > 0, .visual, .visualLine:
            if range.length == 0 {
                mode = .normal
            } else {
                if mode == .normal { mode = .visual }
                anchor = range.location
                head = max(range.location, NSMaxRange(range) - 1)
            }
            pending = []
            host?.vimStateDidChange()
        default:
            break
        }
    }

    // MARK: Parsing

    private enum Motion: Equatable {
        case left, right, up, down
        case wordForward(Bool), wordBackward(Bool), wordEnd(Bool)
        case lineStart, firstNonBlank, lineEnd, nextLineFirstNonBlank, prevLineFirstNonBlank
        case lastLine, firstLine
        case find(Character, forward: Bool, till: Bool), repeatFind(reverse: Bool)
        case matchPair, paragraphForward, paragraphBackward
        case searchNext(reverse: Bool)
    }

    private enum Operator: Character { case delete = "d", change = "c", yank = "y", indent = ">", outdent = "<" }

    private struct TextObject: Equatable { let inner: Bool; let kind: Character }

    private enum Command {
        case motion(Motion)
        case op(Operator, Motion)
        case opLine(Operator)
        case opObject(Operator, TextObject)
        case object(TextObject)
        case key(Character)
        case replace(Character)
        case z(Character)
        case bigZ(Character)
    }

    private enum Parse { case more, invalid, done(Command, count: Int?) }
    private enum MotionParse { case more, none, found(Motion) }

    private func parse(_ keys: [Character]) -> Parse {
        var i = 0
        func readCount() -> Int? {
            var digits = ""
            while i < keys.count, keys[i].isASCII, let d = keys[i].wholeNumberValue, !(digits.isEmpty && d == 0) {
                digits.append(keys[i])
                i += 1
            }
            return digits.isEmpty ? nil : min(Int(digits.prefix(6)) ?? 1, 99_999)
        }
        let count1 = readCount()
        guard i < keys.count else { return .more }
        let k = keys[i]
        i += 1

        switch parseMotion(keys, &i, first: k) {
        case .more: return .more
        case .found(let m): return .done(.motion(m), count: count1)
        case .none: break
        }

        if isVisual {
            if k == "i" || k == "a" {
                guard i < keys.count else { return .more }
                return .done(.object(TextObject(inner: k == "i", kind: keys[i])), count: count1)
            }
            if k == "r" {
                guard i < keys.count else { return .more }
                return .done(.replace(keys[i]), count: count1)
            }
            return "dxXycsSCR<>~uUJpPoOvVDY:\u{1B}".contains(k) ? .done(.key(k), count: count1) : .invalid
        }

        if let op = Operator(rawValue: k) {
            let count2 = readCount()
            guard i < keys.count else { return .more }
            let k2 = keys[i]
            i += 1
            let count: Int? = (count1 == nil && count2 == nil) ? nil : (count1 ?? 1) * (count2 ?? 1)
            if k2 == k { return .done(.opLine(op), count: count) }
            if k2 == "i" || k2 == "a" {
                guard i < keys.count else { return .more }
                return .done(.opObject(op, TextObject(inner: k2 == "i", kind: keys[i])), count: count)
            }
            switch parseMotion(keys, &i, first: k2) {
            case .more: return .more
            case .found(let m): return .done(.op(op, m), count: count)
            case .none: return .invalid
            }
        }

        switch k {
        case "r", "z", "Z":
            guard i < keys.count else { return .more }
            let arg = keys[i]
            let command: Command = k == "r" ? .replace(arg) : (k == "z" ? .z(arg) : .bigZ(arg))
            return .done(command, count: count1)
        default:
            let simple = "xXsSDCYpPJ~u.*#iaIAoOvV:/?" + String([VimKeys.ctrlR, VimKeys.ctrlD, VimKeys.ctrlU,
                                                                  VimKeys.ctrlF, VimKeys.ctrlB, VimKeys.escape])
            return simple.contains(k) ? .done(.key(k), count: count1) : .invalid
        }
    }

    private func parseMotion(_ keys: [Character], _ i: inout Int, first k: Character) -> MotionParse {
        switch k {
        case "h", VimKeys.backspace: return .found(.left)
        case "l", " ": return .found(.right)
        case "j": return .found(.down)
        case "k": return .found(.up)
        case "w": return .found(.wordForward(false))
        case "W": return .found(.wordForward(true))
        case "b": return .found(.wordBackward(false))
        case "B": return .found(.wordBackward(true))
        case "e": return .found(.wordEnd(false))
        case "E": return .found(.wordEnd(true))
        case "0": return .found(.lineStart)
        case "^": return .found(.firstNonBlank)
        case "$": return .found(.lineEnd)
        case VimKeys.enter, "+": return .found(.nextLineFirstNonBlank)
        case "-": return .found(.prevLineFirstNonBlank)
        case "G": return .found(.lastLine)
        case "g":
            guard i < keys.count else { return .more }
            if keys[i] == "g" { i += 1; return .found(.firstLine) }
            return .none
        case "f", "F", "t", "T":
            guard i < keys.count else { return .more }
            let c = keys[i]
            i += 1
            return .found(.find(c, forward: k == "f" || k == "t", till: k == "t" || k == "T"))
        case ";": return .found(.repeatFind(reverse: false))
        case ",": return .found(.repeatFind(reverse: true))
        case "%": return .found(.matchPair)
        case "}": return .found(.paragraphForward)
        case "{": return .found(.paragraphBackward)
        case "n": return .found(.searchNext(reverse: false))
        case "N": return .found(.searchNext(reverse: true))
        default: return .none
        }
    }

    // MARK: Execution

    private func execute(_ command: Command, count: Int?, keys: [Character]) {
        switch command {
        case .motion(let m):
            move(m, count: count)

        case .op(let op, var m):
            let p = cursor
            if op == .change, case .wordForward(let big) = m, !isBlank(at: p) { m = .wordEnd(big) } // cw == ce
            guard let target = evaluate(m, from: p, count: count, op: op) else { return }
            desiredColumn = nil
            let (range, linewise) = operatorRange(from: p, to: target)
            apply(op, range, linewise: linewise, cursorFrom: p)
            record(keys, op: op)

        case .opLine(let op):
            let p = cursor
            let start = lineStart(p)
            var end = start
            for _ in 0..<max(count ?? 1, 1) {
                let next = lineEnd(end)
                if next == end { break }
                end = next
            }
            apply(op, NSRange(location: start, length: end - start), linewise: true, cursorFrom: p)
            record(keys, op: op)

        case .opObject(let op, let object):
            guard let (range, linewise) = textObject(object, at: cursor) else { return }
            apply(op, range, linewise: linewise, cursorFrom: cursor)
            record(keys, op: op)

        case .object(let object):
            guard let (range, linewise) = textObject(object, at: head), range.length > 0 else { return }
            anchor = range.location
            head = max(range.location, NSMaxRange(range) - 1)
            if linewise { mode = .visualLine }
            updateVisualSelection()

        case .replace(let c):
            if isVisual { visualReplace(with: c) } else if replaceCharacters(with: c, count: max(count ?? 1, 1)) {
                record(keys, entersInsert: false)
            }

        case .z(let c):
            switch c {
            case "z", ".": host?.vimScroll(.center)
            case "t", VimKeys.enter: host?.vimScroll(.top)
            case "b", "-": host?.vimScroll(.bottom)
            default: break
            }

        case .bigZ(let c):
            if c == "Z" { host?.vimExecute(.writeQuit) } else if c == "Q" { host?.vimExecute(.quit(force: true)) }

        case .key(let k):
            if isVisual { visualKey(k) } else { normalKey(k, count: count, keys: keys) }
        }
    }

    private func normalKey(_ k: Character, count: Int?, keys: [Character]) {
        let c = max(count ?? 1, 1)
        let p = cursor
        switch k {
        case VimKeys.escape:
            break
        case "x":
            let end = lineContentEnd(p)
            guard end > p else { return }
            let q = advance(p, by: c, limit: end)
            apply(.delete, NSRange(location: p, length: q - p), linewise: false, cursorFrom: p)
            record(keys, entersInsert: false)
        case "X":
            let start = lineStart(p)
            var q = p
            for _ in 0..<c where q > start { q = prev(q) }
            guard q < p else { return }
            apply(.delete, NSRange(location: q, length: p - q), linewise: false, cursorFrom: p)
            record(keys, entersInsert: false)
        case "s":
            let q = advance(p, by: c, limit: lineContentEnd(p))
            apply(.change, NSRange(location: p, length: q - p), linewise: false, cursorFrom: p)
            record(keys, entersInsert: true)
        case "S": execute(.opLine(.change), count: count, keys: keys)
        case "D": execute(.op(.delete, .lineEnd), count: count, keys: keys)
        case "C": execute(.op(.change, .lineEnd), count: count, keys: keys)
        case "Y": execute(.opLine(.yank), count: count, keys: keys)
        case "p", "P":
            put(after: k == "p", count: c)
            record(keys, entersInsert: false)
        case "J":
            join(lines: max(c, 2))
            record(keys, entersInsert: false)
        case "~":
            let q = advance(p, by: c, limit: lineContentEnd(p))
            guard q > p else { return }
            let range = NSRange(location: p, length: q - p)
            host?.vimReplace(range, with: Self.toggledCase(text.substring(with: range)))
            setCursor(q)
            record(keys, entersInsert: false)
        case "u":
            for _ in 0..<c { host?.vimUndo() }
            setCursor(host?.vimSelection.location ?? 0)
        case VimKeys.ctrlR:
            for _ in 0..<c { host?.vimRedo() }
            setCursor(host?.vimSelection.location ?? 0)
        case ".":
            guard !lastChange.isEmpty, !replaying else { return }
            let change = lastChange
            replaying = true
            for _ in 0..<c { for key in change { handle(key) } }
            replaying = false
        case "*", "#":
            guard let (range, _) = textObject(TextObject(inner: true, kind: "w"), at: p), range.length > 0,
                  !isBlank(at: range.location) else { return }
            let word = NSRegularExpression.escapedPattern(for: text.substring(with: range))
            lastSearch = ("\\b" + word + "\\b", k == "*")
            if let q = search(lastSearch!.pattern, forward: k == "*", from: p, count: c) { setCursor(q) }
        case "i":
            enterInsert(at: p)
            record(keys, entersInsert: true)
        case "a":
            let end = lineContentEnd(p)
            enterInsert(at: end > lineStart(p) ? min(next(p), end) : p)
            record(keys, entersInsert: true)
        case "I":
            enterInsert(at: firstNonBlank(lineStart(p)))
            record(keys, entersInsert: true)
        case "A":
            enterInsert(at: lineContentEnd(p))
            record(keys, entersInsert: true)
        case "o":
            let end = lineContentEnd(p)
            let indent = leadingWhitespace(lineStart(p))
            host?.vimReplace(NSRange(location: end, length: 0), with: "\n" + indent)
            enterInsert(at: end + 1 + indent.utf16.count)
            record(keys, entersInsert: true)
        case "O":
            let start = lineStart(p)
            let indent = leadingWhitespace(start)
            host?.vimReplace(NSRange(location: start, length: 0), with: indent + "\n")
            enterInsert(at: start + indent.utf16.count)
            record(keys, entersInsert: true)
        case "v", "V":
            anchor = p
            head = p
            mode = k == "v" ? .visual : .visualLine
            updateVisualSelection()
        case ":", "/", "?":
            mode = .command(k)
            commandText = ""
        case VimKeys.ctrlD, VimKeys.ctrlU, VimKeys.ctrlF, VimKeys.ctrlB:
            let page = host?.vimVisibleLineCount() ?? 20
            let delta: Int
            switch k {
            case VimKeys.ctrlD: delta = max(page / 2, 1)
            case VimKeys.ctrlU: delta = -max(page / 2, 1)
            case VimKeys.ctrlF: delta = max(page - 2, 1)
            default: delta = -max(page - 2, 1)
            }
            if let q = vertical(p, by: delta) { setCursor(q) }
        default:
            break
        }
    }

    private func visualKey(_ k: Character) {
        let (selection, selectionIsLinewise) = visualRange
        let linesRange: NSRange = {
            let a = lineStart(selection.location)
            let b = lineEnd(max(selection.location, NSMaxRange(selection) - 1))
            return NSRange(location: a, length: b - a)
        }()
        switch k {
        case VimKeys.escape:
            exitVisual(to: head)
        case "v":
            if mode == .visual { exitVisual(to: head) } else { mode = .visual; updateVisualSelection() }
        case "V":
            if mode == .visualLine { exitVisual(to: head) } else { mode = .visualLine; updateVisualSelection() }
        case "o", "O":
            swap(&anchor, &head)
            updateVisualSelection()
        case "d", "x":
            mode = .normal
            apply(.delete, selection, linewise: selectionIsLinewise, cursorFrom: selection.location)
        case "X", "D":
            mode = .normal
            apply(.delete, linesRange, linewise: true, cursorFrom: selection.location)
        case "y":
            mode = .normal
            apply(.yank, selection, linewise: selectionIsLinewise, cursorFrom: selection.location)
            setCursor(selection.location)
        case "Y":
            mode = .normal
            apply(.yank, linesRange, linewise: true, cursorFrom: selection.location)
        case "c", "s":
            mode = .normal
            apply(.change, selection, linewise: selectionIsLinewise, cursorFrom: selection.location)
        case "C", "S", "R":
            mode = .normal
            apply(.change, linesRange, linewise: true, cursorFrom: selection.location)
        case ">", "<":
            mode = .normal
            apply(k == ">" ? .indent : .outdent, linesRange, linewise: true, cursorFrom: selection.location)
        case "~", "u", "U":
            mode = .normal
            let original = text.substring(with: selection)
            let changed = k == "~" ? Self.toggledCase(original) : (k == "u" ? original.lowercased() : original.uppercased())
            host?.vimReplace(selection, with: changed)
            setCursor(selection.location)
        case "J":
            mode = .normal
            let lines = text.substring(with: linesRange).filter { $0 == "\n" }.count
            setCursor(linesRange.location)
            join(lines: max(lines, 2))
        case "p", "P":
            mode = .normal
            let old = register
            register = Register(text: text.substring(with: selection), linewise: selectionIsLinewise)
            host?.vimReplace(selection, with: old.text)
            setCursor(selection.location)
        case ":":
            mode = .command(":")
            commandText = ""
        default:
            break
        }
    }

    // MARK: Motions

    private struct Target { var pos: Int; var inclusive = false; var linewise = false }

    private func move(_ m: Motion, count: Int?) {
        let from = isVisual ? head : cursor
        guard let target = evaluate(m, from: from, count: count, op: nil) else { return }
        switch m {
        case .up, .down: break
        case .lineEnd: desiredColumn = Int.max
        default: desiredColumn = nil
        }
        if isVisual {
            head = clampNormal(target.pos)
            updateVisualSelection()
        } else {
            setCursor(target.pos)
        }
    }

    private func evaluate(_ m: Motion, from p: Int, count: Int?, op: Operator?) -> Target? {
        let c = max(count ?? 1, 1)
        switch m {
        case .left:
            let start = lineStart(p)
            var q = p
            for _ in 0..<c where q > start { q = prev(q) }
            return Target(pos: q)
        case .right:
            let q = advance(p, by: c, limit: lineContentEnd(p))
            if op == nil && q >= lineContentEnd(p) && q == p { return nil }
            return Target(pos: q)
        case .up, .down:
            guard let q = vertical(p, by: m == .down ? c : -c) else { return nil }
            return Target(pos: q, linewise: true)
        case .wordForward(let big):
            var q = p
            for _ in 0..<c { q = wordForward(q, big: big) }
            if op != nil, lineStart(q) > lineStart(p), lineContentEnd(p) > p {
                q = lineContentEnd(p) // `dw` on the last word stops at the end of the line
            }
            return Target(pos: q)
        case .wordBackward(let big):
            var q = p
            for _ in 0..<c { q = wordBackward(q, big: big) }
            return Target(pos: q)
        case .wordEnd(let big):
            var q = p
            for _ in 0..<c { q = wordEnd(q, big: big) }
            return Target(pos: q, inclusive: true)
        case .lineStart:
            return Target(pos: lineStart(p))
        case .firstNonBlank:
            return Target(pos: firstNonBlank(lineStart(p)))
        case .lineEnd:
            var start = lineStart(p)
            if c > 1, let q = vertical(p, by: c - 1) { start = lineStart(q) }
            return Target(pos: lineContentEnd(start))
        case .nextLineFirstNonBlank, .prevLineFirstNonBlank:
            guard let q = vertical(p, by: m == .nextLineFirstNonBlank ? c : -c) else { return nil }
            desiredColumn = nil
            return Target(pos: firstNonBlank(lineStart(q)), linewise: true)
        case .lastLine:
            let start = count != nil ? lineStartOfLine(c) : lastLineStart
            return Target(pos: firstNonBlank(start), linewise: true)
        case .firstLine:
            return Target(pos: firstNonBlank(lineStartOfLine(c)), linewise: true)
        case .find(let char, let forward, let till):
            lastFind = (char, forward, till)
            return find(char, forward: forward, till: till, count: c, from: p, repeating: false)
        case .repeatFind(let reverse):
            guard let f = lastFind else { return nil }
            return find(f.char, forward: reverse ? !f.forward : f.forward, till: f.till, count: c, from: p, repeating: true)
        case .matchPair:
            guard let q = matchPair(from: p) else { return nil }
            return Target(pos: q, inclusive: true)
        case .paragraphForward, .paragraphBackward:
            var q = p
            for _ in 0..<c { q = paragraph(from: q, forward: m == .paragraphForward) }
            return Target(pos: q)
        case .searchNext(let reverse):
            guard let s = lastSearch else { message = Self.modeLabel("E35: No previous regular expression"); return nil }
            guard let q = search(s.pattern, forward: reverse ? !s.forward : s.forward, from: p, count: c) else { return nil }
            return Target(pos: q)
        }
    }

    private func operatorRange(from p: Int, to t: Target) -> (NSRange, Bool) {
        if t.linewise {
            let a = lineStart(min(p, t.pos))
            let b = lineEnd(max(p, t.pos))
            return (NSRange(location: a, length: b - a), true)
        }
        let lo = min(p, t.pos)
        var hi = max(p, t.pos)
        if t.inclusive && hi < n { hi = next(hi) }
        return (NSRange(location: lo, length: hi - lo), false)
    }

    /// Moves `delta` lines keeping the desired column. Nil if no movement is possible.
    private func vertical(_ p: Int, by delta: Int) -> Int? {
        let column = desiredColumn ?? (p - lineStart(p))
        if desiredColumn == nil { desiredColumn = column }
        var start = lineStart(p)
        var moved = 0
        if delta > 0 {
            for _ in 0..<delta {
                guard let next = nextLineStart(start) else { break }
                start = next
                moved += 1
            }
        } else {
            for _ in 0..<(-delta) {
                guard let previous = previousLineStart(start) else { break }
                start = previous
                moved += 1
            }
        }
        guard moved > 0 else { return nil }
        let end = lineContentEnd(start)
        return column >= end - start ? end : start + column
    }

    private func find(_ c: Character, forward: Bool, till: Bool, count: Int, from p: Int, repeating: Bool) -> Target? {
        let start = lineStart(p), end = lineContentEnd(p)
        let needle = String(c)
        let width = needle.utf16.count
        var found = 0
        if forward {
            var i = p + 1 + (till && repeating ? 1 : 0)
            while i + width <= end {
                if text.substring(with: NSRange(location: i, length: width)) == needle {
                    found += 1
                    if found == count { return Target(pos: till ? i - 1 : i, inclusive: true) }
                }
                i += 1
            }
        } else {
            var i = p - 1 - (till && repeating ? 1 : 0)
            while i >= start {
                if i + width <= n, text.substring(with: NSRange(location: i, length: width)) == needle {
                    found += 1
                    if found == count { return Target(pos: till ? i + 1 : i) }
                }
                i -= 1
            }
        }
        return nil
    }

    private func matchPair(from p: Int) -> Int? {
        let pairs: [unichar: (unichar, Bool)] = [
            u("("): (u(")"), true), u(")"): (u("("), false),
            u("["): (u("]"), true), u("]"): (u("["), false),
            u("{"): (u("}"), true), u("}"): (u("{"), false),
        ]
        var i = p
        let end = lineContentEnd(p)
        while i < end, pairs[ch(i)] == nil { i += 1 }
        guard i < end, let (other, forward) = pairs[ch(i)] else { return nil }
        let same = ch(i)
        var depth = 0
        var j = i
        while j >= 0 && j < n {
            if ch(j) == same { depth += 1 } else if ch(j) == other {
                depth -= 1
                if depth == 0 { return j }
            }
            j += forward ? 1 : -1
        }
        return nil
    }

    private func paragraph(from p: Int, forward: Bool) -> Int {
        var start = lineStart(p)
        if forward {
            while isBlankLine(start) { guard let next = nextLineStart(start) else { return n }; start = next }
            while !isBlankLine(start) { guard let next = nextLineStart(start) else { return n }; start = next }
        } else {
            while isBlankLine(start) { guard let prev = previousLineStart(start) else { return 0 }; start = prev }
            while !isBlankLine(start) { guard let prev = previousLineStart(start) else { return 0 }; start = prev }
        }
        return start
    }

    // MARK: Words

    private func charClass(_ i: Int, big: Bool) -> Int {
        let c = ch(i)
        if c == 32 || c == 9 || isNewline(c) { return 0 }
        if big || c == 95 || (0xD800...0xDFFF).contains(c) { return 1 }
        if let scalar = Unicode.Scalar(c), CharacterSet.alphanumerics.contains(scalar) { return 1 }
        return 2
    }

    private func wordForward(_ p: Int, big: Bool) -> Int {
        var q = p
        guard q < n else { return n }
        let cls = charClass(q, big: big)
        if cls != 0 { while q < n && charClass(q, big: big) == cls { q += 1 } }
        while q < n && charClass(q, big: big) == 0 {
            if isNewline(ch(q)) {
                q += 1
                if q < n && isNewline(ch(q)) { return q } // stop at empty lines
                continue
            }
            q += 1
        }
        return q
    }

    private func wordBackward(_ p: Int, big: Bool) -> Int {
        guard p > 0 else { return 0 }
        var q = p - 1
        while q > 0 && charClass(q, big: big) == 0 {
            if isNewline(ch(q)) && isNewline(ch(q - 1)) { return q } // empty line
            q -= 1
        }
        let cls = charClass(q, big: big)
        while q > 0 && charClass(q - 1, big: big) == cls { q -= 1 }
        return q
    }

    private func wordEnd(_ p: Int, big: Bool) -> Int {
        var q = p + 1
        guard q < n else { return max(n - 1, 0) }
        while q < n && charClass(q, big: big) == 0 { q += 1 }
        guard q < n else { return max(n - 1, 0) }
        let cls = charClass(q, big: big)
        while q + 1 < n && charClass(q + 1, big: big) == cls { q += 1 }
        return q
    }

    // MARK: Text objects

    private func textObject(_ object: TextObject, at p: Int) -> (NSRange, Bool)? {
        switch object.kind {
        case "w", "W": return wordObject(at: p, inner: object.inner, big: object.kind == "W")
        case "\"", "'", "`": return quoteObject(at: p, quote: u(object.kind), inner: object.inner)
        case "(", ")", "b": return bracketObject(at: p, open: u("("), close: u(")"), inner: object.inner)
        case "[", "]": return bracketObject(at: p, open: u("["), close: u("]"), inner: object.inner)
        case "{", "}", "B": return bracketObject(at: p, open: u("{"), close: u("}"), inner: object.inner)
        case "<", ">": return bracketObject(at: p, open: u("<"), close: u(">"), inner: object.inner)
        case "p": return paragraphObject(at: p, inner: object.inner)
        default: return nil
        }
    }

    private func wordObject(at p: Int, inner: Bool, big: Bool) -> (NSRange, Bool)? {
        let start = lineStart(p), end = lineContentEnd(p)
        guard end > start else { return nil }
        let q = min(p, end - 1)
        let cls = charClass(q, big: big)
        var lo = q, hi = q + 1
        while lo > start && charClass(lo - 1, big: big) == cls { lo -= 1 }
        while hi < end && charClass(hi, big: big) == cls { hi += 1 }
        if !inner {
            if cls != 0 {
                var trailing = hi
                while trailing < end && charClass(trailing, big: big) == 0 { trailing += 1 }
                if trailing > hi { hi = trailing } else {
                    while lo > start && charClass(lo - 1, big: big) == 0 { lo -= 1 }
                }
            } else if hi < end {
                let next = charClass(hi, big: big)
                while hi < end && charClass(hi, big: big) == next { hi += 1 }
            }
        }
        return (NSRange(location: lo, length: hi - lo), false)
    }

    private func quoteObject(at p: Int, quote: unichar, inner: Bool) -> (NSRange, Bool)? {
        let start = lineStart(p), end = lineContentEnd(p)
        var quotes: [Int] = []
        for i in start..<end where ch(i) == quote && (i == start || ch(i - 1) != u("\\")) { quotes.append(i) }
        var pair: (Int, Int)?
        var k = 0
        while k + 1 < quotes.count {
            if quotes[k] <= p && p <= quotes[k + 1] { pair = (quotes[k], quotes[k + 1]); break }
            k += 2
        }
        if pair == nil {
            k = 0
            while k + 1 < quotes.count {
                if quotes[k] > p { pair = (quotes[k], quotes[k + 1]); break }
                k += 2
            }
        }
        guard let (a, b) = pair else { return nil }
        if inner { return (NSRange(location: a + 1, length: b - a - 1), false) }
        var hi = b + 1
        while hi < end && (ch(hi) == 32 || ch(hi) == 9) { hi += 1 }
        return (NSRange(location: a, length: hi - a), false)
    }

    private func bracketObject(at p: Int, open: unichar, close: unichar, inner: Bool) -> (NSRange, Bool)? {
        guard n > 0 else { return nil }
        let p = min(p, n - 1)
        var startIndex: Int?
        if ch(p) == open {
            startIndex = p
        } else {
            var depth = 0
            var i = ch(p) == close ? p - 1 : p
            while i >= 0 {
                if ch(i) == close { depth += 1 } else if ch(i) == open {
                    if depth == 0 { startIndex = i; break }
                    depth -= 1
                }
                i -= 1
            }
        }
        guard let a = startIndex else { return nil }
        var depth = 0
        var j = a + 1
        while j < n {
            if ch(j) == open { depth += 1 } else if ch(j) == close {
                if depth == 0 {
                    return inner ? (NSRange(location: a + 1, length: j - a - 1), false)
                                 : (NSRange(location: a, length: j - a + 1), false)
                }
                depth -= 1
            }
            j += 1
        }
        return nil
    }

    private func paragraphObject(at p: Int, inner: Bool) -> (NSRange, Bool)? {
        let line = lineStart(p)
        let blank = isBlankLine(line)
        var first = line
        while let prev = previousLineStart(first), isBlankLine(prev) == blank { first = prev }
        var last = line
        while let next = nextLineStart(last), next < n, isBlankLine(next) == blank { last = next }
        if !inner {
            while let next = nextLineStart(last), next < n, isBlankLine(next) != blank { last = next }
        }
        let end = lineEnd(last)
        return (NSRange(location: first, length: end - first), true)
    }

    // MARK: Editing

    private func apply(_ op: Operator, _ range: NSRange, linewise: Bool, cursorFrom: Int) {
        guard let host else { return }
        var range = range
        let content = text.substring(with: range)
        switch op {
        case .yank:
            register = Register(text: linewise ? Self.asLines(content) : content, linewise: linewise)
            if linewise {
                if range.location < lineStart(cursorFrom) { setCursor(firstNonBlank(range.location)) } else { setCursor(cursorFrom) }
            } else {
                setCursor(range.location)
            }
        case .delete:
            if linewise {
                // Deleting the final line(s) with no newline after them: take the preceding newline instead.
                if NSMaxRange(range) >= n, range.location > 0, range.length == 0 || !isNewline(ch(NSMaxRange(range) - 1)) {
                    range = NSRange(location: range.location - 1, length: range.length + 1)
                }
                register = Register(text: Self.asLines(content), linewise: true)
                host.vimReplace(range, with: "")
                var p = min(range.location, n)
                if p == n && n > 0 && isNewline(ch(n - 1)) { p = lineStart(n - 1) }
                setCursor(firstNonBlank(lineStart(p)))
            } else {
                register = Register(text: content, linewise: false)
                host.vimReplace(range, with: "")
                setCursor(range.location)
            }
        case .change:
            if linewise {
                var body = range
                if body.length > 0 && isNewline(ch(NSMaxRange(body) - 1)) { body.length -= 1 }
                let indent = leadingWhitespace(range.location)
                register = Register(text: Self.asLines(content), linewise: true)
                host.vimReplace(body, with: indent)
                enterInsert(at: range.location + indent.utf16.count)
            } else {
                register = Register(text: content, linewise: false)
                host.vimReplace(range, with: "")
                enterInsert(at: range.location)
            }
        case .indent, .outdent:
            let start = lineStart(range.location)
            let end = linewise ? NSMaxRange(range) : lineEnd(max(range.location, NSMaxRange(range) - 1))
            let block = text.substring(with: NSRange(location: start, length: end - start))
            let shifted = block.components(separatedBy: "\n").map { line -> String in
                if op == .indent { return line.isEmpty ? line : "    " + line }
                var removed = 0
                var result = Substring(line)
                while removed < 4, let first = result.first, first == " " || first == "\t" {
                    removed += first == "\t" ? 4 : 1
                    result = result.dropFirst()
                }
                return String(result)
            }.joined(separator: "\n")
            if shifted != block { host.vimReplace(NSRange(location: start, length: end - start), with: shifted) }
            setCursor(firstNonBlank(start))
        }
    }

    private func put(after: Bool, count: Int) {
        guard let host, !register.text.isEmpty else { return }
        let p = cursor
        if register.linewise {
            var block = String(repeating: register.text, count: count)
            if after {
                let end = lineEnd(p)
                if end == lineContentEnd(p) {
                    block = "\n" + String(block.dropLast())
                    host.vimReplace(NSRange(location: end, length: 0), with: block)
                    setCursor(firstNonBlank(end + 1))
                } else {
                    host.vimReplace(NSRange(location: end, length: 0), with: block)
                    setCursor(firstNonBlank(end))
                }
            } else {
                let start = lineStart(p)
                host.vimReplace(NSRange(location: start, length: 0), with: block)
                setCursor(firstNonBlank(start))
            }
        } else {
            let block = String(repeating: register.text, count: count)
            let end = lineContentEnd(p)
            let at = after && end > lineStart(p) ? min(next(p), end) : p
            host.vimReplace(NSRange(location: at, length: 0), with: block)
            setCursor(at + max(block.utf16.count - 1, 0))
        }
    }

    private func join(lines: Int) {
        guard let host else { return }
        var p = cursor
        for _ in 0..<(lines - 1) {
            let end = lineContentEnd(p)
            guard end < n else { break }
            let nextStart = lineEnd(end)
            var firstText = nextStart
            while firstText < n && (ch(firstText) == 32 || ch(firstText) == 9) { firstText += 1 }
            let nextIsEmpty = firstText >= n || isNewline(ch(firstText))
            let lineIsEmpty = end == lineStart(end)
            let endsWithSpace = end > lineStart(end) && (ch(end - 1) == 32 || ch(end - 1) == 9)
            let startsWithParen = firstText < n && ch(firstText) == u(")")
            let separator = (nextIsEmpty || lineIsEmpty || endsWithSpace || startsWithParen) ? "" : " "
            host.vimReplace(NSRange(location: end, length: firstText - end), with: separator)
            p = end
        }
        setCursor(p)
    }

    private func replaceCharacters(with c: Character, count: Int) -> Bool {
        let p = cursor
        let end = lineContentEnd(p)
        var q = p
        var replaced = 0
        while replaced < count && q < end { q = next(q); replaced += 1 }
        guard replaced == count, q > p else { return false }
        let replacement = c == VimKeys.enter ? "\n" : String(repeating: String(c), count: count)
        host?.vimReplace(NSRange(location: p, length: q - p), with: replacement)
        setCursor(c == VimKeys.enter ? p + 1 : p + replacement.utf16.count - 1)
        return true
    }

    private func visualReplace(with c: Character) {
        let (range, _) = visualRange
        mode = .normal
        let replaced = String(text.substring(with: range).map { $0.isNewline ? $0 : c })
        host?.vimReplace(range, with: replaced)
        setCursor(range.location)
    }

    private func record(_ keys: [Character], op: Operator) {
        guard op != .yank else { return }
        record(keys, entersInsert: op == .change)
    }

    private func record(_ keys: [Character], entersInsert: Bool) {
        guard !replaying else { return }
        if entersInsert {
            recording = keys
        } else {
            lastChange = keys
            recording = nil
        }
    }

    // MARK: Modes

    private func enterInsert(at p: Int) {
        mode = .insert
        desiredColumn = nil
        host?.vimSelection = NSRange(location: min(max(p, 0), n), length: 0)
        host?.vimBeginInsertSession()
    }

    private func exitInsert() {
        mode = .normal
        if !replaying, let keys = recording { lastChange = keys + [VimKeys.escape] }
        recording = nil
        let p = host?.vimSelection.location ?? 0
        setCursor(p > lineStart(p) ? prev(p) : p)
    }

    private var visualRange: (NSRange, Bool) {
        let lo = min(anchor, head), hi = max(anchor, head)
        if mode == .visualLine {
            let a = lineStart(lo), b = lineEnd(hi)
            return (NSRange(location: a, length: b - a), true)
        }
        let end = hi < n ? next(hi) : n
        return (NSRange(location: lo, length: end - lo), false)
    }

    private func updateVisualSelection() {
        host?.vimSelection = visualRange.0
    }

    private func exitVisual(to p: Int) {
        mode = .normal
        setCursor(p)
    }

    private func handleCommandLine(_ k: Character, prefix: Character) {
        switch k {
        case VimKeys.escape:
            mode = .normal
            commandText = ""
            setCursor(cursor)
        case VimKeys.backspace:
            if commandText.isEmpty { mode = .normal } else { commandText.removeLast() }
        case VimKeys.enter:
            let input = commandText
            commandText = ""
            mode = .normal
            if prefix == ":" {
                runEx(input)
            } else {
                guard let pattern = input.isEmpty ? lastSearch?.pattern : input else { return }
                lastSearch = (pattern, prefix == "/")
                if let q = search(pattern, forward: prefix == "/", from: cursor, count: 1) { setCursor(q) }
            }
        default:
            commandText.append(k)
        }
    }

    private func runEx(_ input: String) {
        let command = input.trimmingCharacters(in: .whitespaces)
        switch command {
        case "": return
        case "w", "w!", "write": host?.vimExecute(.write)
        case "q", "quit": host?.vimExecute(.quit(force: false))
        case "q!", "quit!": host?.vimExecute(.quit(force: true))
        case "wq", "wq!", "x", "x!", "xit": host?.vimExecute(.writeQuit)
        case "$": setCursor(firstNonBlank(lastLineStart))
        default:
            if let line = Int(command) {
                setCursor(firstNonBlank(lineStartOfLine(max(line, 1))))
            } else if command.hasPrefix("noh") || command.hasPrefix("set") {
                return
            } else {
                message = Self.modeFormat("E492: Not an editor command: %@", command)
            }
        }
    }

    // MARK: Search

    private func search(_ pattern: String, forward: Bool, from p: Int, count: Int) -> Int? {
        guard !pattern.isEmpty else { return nil }
        let vimified = pattern.replacingOccurrences(of: "\\<", with: "\\b").replacingOccurrences(of: "\\>", with: "\\b")
        let options: NSRegularExpression.Options = pattern == pattern.lowercased() ? [.caseInsensitive] : [] // smartcase
        guard let regex = (try? NSRegularExpression(pattern: vimified, options: options))
                ?? (try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: pattern), options: options)) else {
            return nil
        }
        let hits = regex.matches(in: text as String, range: NSRange(location: 0, length: n)).map(\.range.location)
        guard let first = hits.first, let last = hits.last else {
            message = Self.modeFormat("E486: Pattern not found: %@", pattern)
            return nil
        }
        var q = p
        for _ in 0..<count {
            if forward {
                if let hit = hits.first(where: { $0 > q }) { q = hit } else { q = first; message = Self.modeLabel("search hit BOTTOM, continuing at TOP") }
            } else {
                if let hit = hits.last(where: { $0 < q }) { q = hit } else { q = last; message = Self.modeLabel("search hit TOP, continuing at BOTTOM") }
            }
        }
        return q
    }

    // MARK: Text helpers

    private var text: NSString { host?.vimText ?? "" }
    private var n: Int { text.length }
    private func ch(_ i: Int) -> unichar { text.character(at: i) }
    private func isNewline(_ c: unichar) -> Bool { c == 10 || c == 13 }
    private func u(_ c: Character) -> unichar { c.utf16.first ?? 0 }

    private var cursor: Int { clampNormal(host?.vimSelection.location ?? 0) }

    private func setCursor(_ p: Int) {
        host?.vimSelection = NSRange(location: clampNormal(p), length: 0)
    }

    /// In normal mode the cursor sits on a character, never after the last one of a line.
    private func clampNormal(_ p: Int) -> Int {
        let p = min(max(p, 0), n)
        let start = lineStart(p), end = lineContentEnd(p)
        if end == start { return start }
        if p >= end { return prev(end) }
        return text.rangeOfComposedCharacterSequence(at: p).location
    }

    private func next(_ i: Int) -> Int { i >= n ? n : NSMaxRange(text.rangeOfComposedCharacterSequence(at: i)) }
    private func prev(_ i: Int) -> Int { i <= 0 ? 0 : text.rangeOfComposedCharacterSequence(at: i - 1).location }

    private func advance(_ p: Int, by count: Int, limit: Int) -> Int {
        var q = p
        for _ in 0..<count where q < limit { q = next(q) }
        return min(q, max(limit, p))
    }

    private func isBlank(at p: Int) -> Bool { p >= n || charClass(p, big: false) == 0 }

    func lineStart(_ p: Int) -> Int {
        var i = min(max(p, 0), n)
        while i > 0 && !isNewline(ch(i - 1)) { i -= 1 }
        return i
    }

    private func lineContentEnd(_ p: Int) -> Int {
        var i = min(max(p, 0), n)
        while i < n && !isNewline(ch(i)) { i += 1 }
        return i
    }

    private func lineEnd(_ p: Int) -> Int {
        let e = lineContentEnd(p)
        guard e < n else { return e }
        return ch(e) == 13 && e + 1 < n && ch(e + 1) == 10 ? e + 2 : e + 1
    }

    /// Like Vim, a trailing newline terminates the last line; it does not start a new one.
    private func nextLineStart(_ start: Int) -> Int? {
        let next = lineEnd(start)
        return next == lineContentEnd(start) || next >= n ? nil : next
    }

    private var lastLineStart: Int {
        n > 0 && isNewline(ch(n - 1)) ? lineStart(n - 1) : lineStart(n)
    }

    private func previousLineStart(_ start: Int) -> Int? {
        guard start > 0 else { return nil }
        var end = start - 1
        if end > 0 && ch(end) == 10 && ch(end - 1) == 13 { end -= 1 }
        return lineStart(end)
    }

    private func lineStartOfLine(_ number: Int) -> Int {
        var start = 0
        for _ in 1..<max(number, 1) {
            guard let next = nextLineStart(start) else { break }
            start = next
        }
        return start
    }

    private func isBlankLine(_ start: Int) -> Bool { lineContentEnd(start) == start }

    private func firstNonBlank(_ start: Int) -> Int {
        var i = start
        let end = lineContentEnd(start)
        while i < end && (ch(i) == 32 || ch(i) == 9) { i += 1 }
        return i
    }

    private func leadingWhitespace(_ start: Int) -> String {
        text.substring(with: NSRange(location: start, length: firstNonBlank(start) - start))
    }

    private static func asLines(_ s: String) -> String { s.hasSuffix("\n") ? s : s + "\n" }

    private static func toggledCase(_ s: String) -> String {
        String(s.map { c -> String in c.isUppercase ? c.lowercased() : c.uppercased() }.joined())
    }
}
