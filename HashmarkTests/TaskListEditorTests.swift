import XCTest
@testable import Hashmark
@testable import HashmarkCore

final class TaskListEditorTests: XCTestCase {

    func testToggleSimple() {
        let text = "# T\n\n- [ ] a\n- [x] b\n"
        let check = TaskListEditor.edit(toSetTaskOnLine: 3, checked: true, in: text)!
        XCTAssertEqual(TaskListEditor.apply(check, to: text), "# T\n\n- [x] a\n- [x] b\n")
        let uncheck = TaskListEditor.edit(toSetTaskOnLine: 4, checked: false, in: text)!
        XCTAssertEqual(TaskListEditor.apply(uncheck, to: text), "# T\n\n- [ ] a\n- [ ] b\n")
    }

    func testToggleVariants() {
        let cases: [(String, Int, String)] = [
            ("* [ ] star", 1, "* [x] star"),
            ("+ [ ] plus", 1, "+ [x] plus"),
            ("12. [ ] ordered", 1, "12. [x] ordered"),
            ("3) [ ] paren", 1, "3) [x] paren"),
            ("    - [ ] indented", 1, "    - [x] indented"),
            ("> - [ ] quoted", 1, "> - [x] quoted"),
            ("> > 1. [ ] double", 1, "> > 1. [x] double"),
            ("\t- [ ] tab", 1, "\t- [x] tab"),
        ]
        for (text, line, expected) in cases {
            let edit = TaskListEditor.edit(toSetTaskOnLine: line, checked: true, in: text)
            XCTAssertNotNil(edit, text)
            XCTAssertEqual(edit.map { TaskListEditor.apply($0, to: text) }, expected)
        }
    }

    func testUppercaseXUnchecks() {
        let text = "- [X] done"
        let edit = TaskListEditor.edit(toSetTaskOnLine: 1, checked: false, in: text)!
        XCTAssertEqual(TaskListEditor.apply(edit, to: text), "- [ ] done")
        XCTAssertEqual(TaskListEditor.isChecked(line: 1, in: text), true)
    }

    func testNonTasks() {
        XCTAssertNil(TaskListEditor.edit(toSetTaskOnLine: 1, checked: true, in: "- plain item"))
        XCTAssertNil(TaskListEditor.edit(toSetTaskOnLine: 1, checked: true, in: "[ ] not a list"))
        XCTAssertNil(TaskListEditor.edit(toSetTaskOnLine: 5, checked: true, in: "- [ ] a"))
        XCTAssertNil(TaskListEditor.edit(toSetTaskOnLine: 0, checked: true, in: "- [ ] a"))
    }

    func testLineEndings() {
        for newline in ["\n", "\r\n", "\r"] {
            let text = ["one", "- [ ] two", "- [ ] three"].joined(separator: newline)
            let edit = TaskListEditor.edit(toSetTaskOnLine: 3, checked: true, in: text)!
            XCTAssertEqual(TaskListEditor.apply(edit, to: text), ["one", "- [ ] two", "- [x] three"].joined(separator: newline))
            let offset = (text as NSString).range(of: "three").location
            XCTAssertEqual(TaskListEditor.lineNumber(atUTF16Offset: offset, in: text as NSString), 3)
        }
    }

    func testUnicodeBeforeTask() {
        let text = "😀 emoji line\n- [ ] ünïcödé 🎉"
        let edit = TaskListEditor.edit(toSetTaskOnLine: 2, checked: true, in: text)!
        XCTAssertEqual(TaskListEditor.apply(edit, to: text), "😀 emoji line\n- [x] ünïcödé 🎉")
    }

    /// Line numbers from cmark must agree with ours even with Unicode line separators.
    func testRendererAndEditorAgreeOnLines() {
        let text = "a\u{2028}b\n\n- [ ] task\r\n- [ ] second"
        let lines = MarkdownRenderer.render(text).taskLines
        XCTAssertEqual(lines, [3, 4])
        for line in lines {
            XCTAssertNotNil(TaskListEditor.edit(toSetTaskOnLine: line, checked: true, in: text), "line \(line)")
        }
    }
}
