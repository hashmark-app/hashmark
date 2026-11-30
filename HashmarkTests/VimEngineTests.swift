import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// In-memory VimHost: behaves like the text view (insert-mode typing goes through `type`).
final class FakeVimHost: VimHost {
    let buffer: NSMutableString
    var selection = NSRange(location: 0, length: 0)
    var executed: [VimExCommand] = []
    private var undoStack: [(String, NSRange)] = []
    private var redoStack: [(String, NSRange)] = []

    init(_ text: String, cursor: Int = 0) {
        buffer = NSMutableString(string: text)
        selection = NSRange(location: cursor, length: 0)
    }

    var vimText: NSString { buffer }
    var vimSelection: NSRange {
        get { selection }
        set { selection = newValue }
    }

    func vimReplace(_ range: NSRange, with text: String) {
        undoStack.append((buffer as String, selection))
        redoStack.removeAll()
        buffer.replaceCharacters(in: range, with: text)
        selection = NSRange(location: range.location + text.utf16.count, length: 0)
    }

    func vimInsertTyped(_ key: Character) {
        switch key {
        case VimKeys.enter: vimReplace(selection, with: "\n")
        case VimKeys.backspace:
            if selection.location > 0 { vimReplace(NSRange(location: selection.location - 1, length: 1), with: "") }
        default: vimReplace(selection, with: String(key))
        }
    }

    func vimUndo() {
        guard let (text, sel) = undoStack.popLast() else { return }
        redoStack.append((buffer as String, selection))
        buffer.setString(text)
        selection = NSRange(location: sel.location, length: 0)
    }

    func vimRedo() {
        guard let (text, sel) = redoStack.popLast() else { return }
        undoStack.append((buffer as String, selection))
        buffer.setString(text)
        selection = NSRange(location: sel.location, length: 0)
    }

    func vimBeginInsertSession() {}
    func vimStateDidChange() {}
    func vimExecute(_ command: VimExCommand) { executed.append(command) }
    func vimVisibleLineCount() -> Int { 10 }
    func vimScroll(_ position: VimScrollPosition) {}
}

final class VimEngineTests: XCTestCase {

    private var host: FakeVimHost!
    private var vim: VimEngine!

    private func setUp(_ text: String, cursor: Int = 0) {
        host = FakeVimHost(text, cursor: cursor)
        vim = VimEngine(host: host)
    }

    /// Types keys; `<esc>` and `<cr>` are escape and enter. Keys the engine
    /// declines (insert-mode typing) are inserted like the text view would.
    private func type(_ keys: String) {
        var s = keys
        s = s.replacingOccurrences(of: "<esc>", with: String(VimKeys.escape))
        s = s.replacingOccurrences(of: "<cr>", with: String(VimKeys.enter))
        s = s.replacingOccurrences(of: "<bs>", with: String(VimKeys.backspace))
        s = s.replacingOccurrences(of: "<C-r>", with: String(VimKeys.ctrlR))
        for key in s where !vim.handle(key) {
            host.vimInsertTyped(key)
        }
    }

    private var text: String { host.buffer as String }
    private var cursor: Int { host.selection.location }

    private func check(_ start: String, at position: Int = 0, _ keys: String, _ expected: String,
                       cursor expectedCursor: Int? = nil, file: StaticString = #filePath, line: UInt = #line) {
        setUp(start, cursor: position)
        type(keys)
        XCTAssertEqual(text, expected, "keys: \(keys)", file: file, line: line)
        if let expectedCursor { XCTAssertEqual(cursor, expectedCursor, "cursor after \(keys)", file: file, line: line) }
    }

    // MARK: Motions

    func testBasicMotions() {
        setUp("hello world\nsecond line\nthird")
        type("w"); XCTAssertEqual(cursor, 6)
        type("e"); XCTAssertEqual(cursor, 10)
        type("b"); XCTAssertEqual(cursor, 6)
        type("$"); XCTAssertEqual(cursor, 10, "$ lands on the last character")
        type("0"); XCTAssertEqual(cursor, 0)
        type("j"); XCTAssertEqual(cursor, 12)
        type("3l"); XCTAssertEqual(cursor, 15)
        type("j"); XCTAssertEqual(cursor, 27, "column is kept but clamped to the shorter line")
        type("k"); XCTAssertEqual(cursor, 15, "desired column restored")
        type("G"); XCTAssertEqual(cursor, 24)
        type("gg"); XCTAssertEqual(cursor, 0)
        type("2G"); XCTAssertEqual(cursor, 12)
        type("100l"); XCTAssertEqual(cursor, 22, "cannot move past the end of the line")
    }

    func testTrailingNewlineIsNotAnExtraLine() {
        setUp("one\ntwo\n")
        type("G"); XCTAssertEqual(cursor, 4)
        type("j"); XCTAssertEqual(cursor, 4)
        check("one\ntwo\n", "Gonew<esc>", "one\ntwo\nnew\n")
        check("one\ntwo\n", "Gdd", "one\n", cursor: 0)
        check("one\ntwo\n", "yyGp", "one\ntwo\none\n")
    }

    func testWordMotionsWithPunctuation() {
        setUp("foo.bar baz")
        type("w"); XCTAssertEqual(cursor, 3)
        type("w"); XCTAssertEqual(cursor, 4)
        type("0W"); XCTAssertEqual(cursor, 8)
        type("B"); XCTAssertEqual(cursor, 0)
    }

    func testFindMotions() {
        setUp("a,b,c,d")
        type("f,"); XCTAssertEqual(cursor, 1)
        type(";"); XCTAssertEqual(cursor, 3)
        type(","); XCTAssertEqual(cursor, 1)
        type("tc"); XCTAssertEqual(cursor, 3)
        type("$Fb"); XCTAssertEqual(cursor, 2)
    }

    func testParagraphAndMatchPair() {
        setUp("a\nb\n\nc\nd")
        type("}"); XCTAssertEqual(cursor, 4)
        type("}"); XCTAssertEqual(cursor, 7, "last paragraph: lands on the final character")
        type("{"); XCTAssertEqual(cursor, 4)
        setUp("x (a [b] c) y", cursor: 0)
        type("%"); XCTAssertEqual(cursor, 10)
        type("%"); XCTAssertEqual(cursor, 2)
    }

    // MARK: Operators

    func testDeleteWord() {
        check("hello world", "dw", "world", cursor: 0)
        check("hello world", "2dw", "")
        check("one two three", "d2w", "three")
        check("hello world", at: 6, "dw", "hello ", cursor: 5)
        check("one\ntwo", at: 0, "dw", "\ntwo", cursor: 0)
        check("hello world", at: 6, "db", "world")
        check("hello world", "de", " world")
    }

    func testChangeWordBehavesLikeChangeToEnd() {
        check("hello world", "cwbye<esc>", "bye world", cursor: 2)
        check("hello world", "ciwhi<esc>", "hi world")
        check("hello world", "Cnew<esc>", "new")
        check("hello world", at: 6, "c$there<esc>", "hello there")
    }

    func testLinewiseOperators() {
        check("one\ntwo\nthree", "jdd", "one\nthree", cursor: 4)
        check("one\ntwo\nthree", "2dd", "three", cursor: 0)
        check("one\ntwo", at: 4, "dd", "one", cursor: 0)
        check("one\ntwo\nthree", "dj", "three")
        check("one\ntwo\nthree", at: 8, "dk", "one")
        check("one\ntwo\nthree", "dG", "")
        check("  one\ntwo", "ccnew<esc>", "  new\ntwo")
        check("a\nb\n", at: 2, "dd", "a\n", cursor: 0)
    }

    func testYankAndPut() {
        check("one\ntwo", "yyp", "one\none\ntwo", cursor: 4)
        check("one\ntwo", "yyjp", "one\ntwo\none", cursor: 8)
        check("one\ntwo", "jyyP", "one\ntwo\ntwo")
        check("ab", "xp", "ba", cursor: 1)
        check("hello world", "yw$p", "hello worldhello ")
        check("abc", "yl3p", "aaaabc")
        check("one two", "dwP", "one two")
        check("one two", "dwwP", "twone o", cursor: 5)
    }

    func testTextObjects() {
        check("foo(bar, baz)", at: 5, "ci(x<esc>", "foo(x)")
        check("foo(bar, baz)", at: 5, "da(", "foo")
        check("say \"hi there\" now", "di\"", "say \"\" now")
        check("say \"hi there\" now", at: 6, "da\"", "say now")
        check("one two three", at: 5, "daw", "one three")
        check("{\n  a\n}", at: 4, "di{", "{}")
        check("a\nb\n\nc", "dip", "\nc")
        check("a [x] b", at: 3, "ci]y<esc>", "a [y] b")
    }

    func testShift() {
        check("- item", ">>", "    - item")
        check("        - item", "<<", "    - item")
        check("a\nb\nc", "2>>", "    a\n    b\nc")
        check("a\n\nb", ">2j", "    a\n\n    b", cursor: 4)
    }

    // MARK: Simple commands

    func testSimpleEdits() {
        check("abc", "x", "bc")
        check("abc", "$x", "ab", cursor: 1)
        check("abc", "3x", "")
        check("abc", "$X", "ac")
        check("abc", "rx", "xbc", cursor: 0)
        check("abc", "3rx", "xxx")
        check("abc", "~~", "ABc")
        check("a\n  b", "J", "a b")
        check("a\nb\nc", "3J", "a b c")
        check("abc", "sX<esc>", "Xbc")
        check("abc def", "Swhole<esc>", "whole")
        check("abc def", at: 4, "D", "abc ", cursor: 3)
    }

    func testInsertCommands() {
        check("abc", "ix<esc>", "xabc", cursor: 0)
        check("abc", "ax<esc>", "axbc", cursor: 1)
        check("  abc", "$Ix<esc>", "  xabc")
        check("abc", "Ad<esc>", "abcd", cursor: 3)
        check("abc", "onew<esc>", "abc\nnew", cursor: 6)
        check("abc", "Onew<esc>", "new\nabc")
        check("  indented", "onext<esc>", "  indented\n  next")
        check("abc", "ix<bs>y<esc>", "yabc")
    }

    func testUndoRedo() {
        setUp("one two")
        type("dw")
        XCTAssertEqual(text, "two")
        type("u")
        XCTAssertEqual(text, "one two")
        type("<C-r>")
        XCTAssertEqual(text, "two")
    }

    func testDotRepeat() {
        check("abc abc abc", "dw.", "abc")
        check("a\nb", "Ax<esc>j.", "ax\nbx")
        check("one two three", "cwX<esc>w.", "X X three")
        check("aaaa", "x..", "a")
        check("a\nb\nc", "dd.", "c")
    }

    func testCountedDotRepeat() {
        check("abcdef", "x3.", "ef")
    }

    // MARK: Visual mode

    func testVisualMode() {
        check("hello world", "vlld", "lo world")
        check("hello world", "vey", "hello world")
        check("one\ntwo\nthree", "Vjd", "three")
        check("hello world", "veU", "HELLO world")
        check("hello world", "wviwchey<esc>", "hello hey")
        check("a\nb\nc", "VjJ", "a b\nc")
        check("abc", "vlrx", "xxc")
        check("- a\n- b", "Vj>", "    - a\n    - b")
        setUp("one two")
        type("yw")
        type("wvep")
        XCTAssertEqual(text, "one one ")
    }

    func testVisualSwapEnds() {
        setUp("abcdef", cursor: 2)
        type("vlo")
        XCTAssertEqual(host.selection, NSRange(location: 2, length: 2))
        type("hd")
        XCTAssertEqual(text, "aef")
    }

    func testMouseSelectionEntersVisual() {
        setUp("hello world")
        vim.selectionChangedExternally(NSRange(location: 0, length: 5))
        XCTAssertEqual(vim.mode, .visual)
        type("d")
        XCTAssertEqual(text, " world")
        XCTAssertEqual(vim.mode, .normal)
    }

    // MARK: Search & ex commands

    func testSearch() {
        setUp("foo bar foo baz foo")
        type("/foo<cr>"); XCTAssertEqual(cursor, 8)
        type("n"); XCTAssertEqual(cursor, 16)
        type("n"); XCTAssertEqual(cursor, 0, "search wraps")
        type("N"); XCTAssertEqual(cursor, 16)
        type("?bar<cr>"); XCTAssertEqual(cursor, 4)
        type("gg*"); XCTAssertEqual(cursor, 8)
        type("/nothing<cr>")
        XCTAssertTrue(vim.statusLine.contains("Pattern not found"))
        setUp("Foo foo")
        type("/foo<cr>"); XCTAssertEqual(cursor, 4, "smartcase: lowercase pattern is case-insensitive")
        type("0/Foo<cr>"); XCTAssertEqual(cursor, 0, "uppercase pattern is case-sensitive")
    }

    func testExCommands() {
        setUp("a\nb\nc")
        type(":w<cr>")
        type(":wq<cr>")
        type(":q!<cr>")
        type(":q<cr>")
        type("ZZ")
        XCTAssertEqual(host.executed, [.write, .writeQuit, .quit(force: true), .quit(force: false), .writeQuit])
        type(":3<cr>")
        XCTAssertEqual(cursor, 4)
        type(":bogus<cr>")
        XCTAssertTrue(vim.statusLine.contains("Not an editor command"))
        type(":xyz<esc>")
        XCTAssertEqual(vim.mode, .normal)
    }

    func testStatusLine() {
        setUp("abc")
        XCTAssertEqual(vim.statusLine, "-- NORMAL --")
        type("i")
        XCTAssertEqual(vim.statusLine, "-- INSERT --")
        type("<esc>V")
        XCTAssertEqual(vim.statusLine, "-- VISUAL LINE --")
        type("<esc>2d")
        XCTAssertEqual(vim.statusLine, "-- NORMAL --   2d")
        type("<esc>:wq")
        XCTAssertEqual(vim.statusLine, ":wq")
    }

    func testRobustAtEdges() {
        for keys in ["x", "dd", "dw", "p", "J", "j", "k", "w", "b", "e", "G", "gg", "$", "%", "}", "{", "ciw", "di(", "n", "~", ".", "u", "yyp", "vd", "Vd"] {
            setUp("")
            type(keys)
            setUp("x")
            type(keys)
        }
        check("😀 a", "x", " a")
        check("a😀b", "lx", "ab")
    }
}
