// What VoiceOver can reach in a running Hashmark window (docs/perf-audit.md).
//   swift scripts/audit-ax.swift <pid>
// Uses the Accessibility API from outside the app, as VoiceOver does (the terminal must be
// allowed under Privacy & Security ▸ Accessibility). For the editor it reads the text area's
// value; for the preview it runs WebKit's accessibility search (VoiceOver's Find, VO-F) for
// sentinels at the start, middle and end of the document.
import ApplicationServices
import Foundation

guard CommandLine.arguments.count > 1, let pid = pid_t(CommandLine.arguments[1]) else {
    print("usage: audit-ax.swift <pid>"); exit(2)
}
guard AXIsProcessTrusted() else { print("{\"error\": \"not trusted for accessibility\"}"); exit(1) }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 30)

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
}
func role(_ e: AXUIElement) -> String { attr(e, kAXRoleAttribute) as? String ?? "" }
func children(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }

// Breadth-first search for the first element with a role, without descending into web content.
func find(_ roleName: String, under root: AXUIElement, limit: Int = 4000) -> AXUIElement? {
    var queue = [root], seen = 0
    while !queue.isEmpty, seen < limit {
        let e = queue.removeFirst(); seen += 1
        if role(e) == roleName { return e }
        if role(e) != "AXWebArea" { queue += children(e) }
    }
    return nil
}

var result: [String: Any] = [:]
guard let window = (attr(app, kAXWindowsAttribute) as? [AXUIElement])?.first else {
    print("{\"error\": \"no window\"}"); exit(1)
}
if let editor = find("AXTextArea", under: window) {
    let count = attr(editor, kAXNumberOfCharactersAttribute) as? Int ?? -1
    let value = attr(editor, kAXValueAttribute) as? String ?? ""
    result["editor"] = ["characters": count, "valueLength": (value as NSString).length,
                        "containsStart": value.contains("AUDITSTART"), "containsMiddle": value.contains("AUDITMIDDLE"),
                        "containsEnd": value.contains("AUDITEND")]
}
if let web = find("AXWebArea", under: window) {
    var preview: [String: Any] = [:]
    for word in ["AUDITSTART", "AUDITMIDDLE", "AUDITEND"] {
        let predicate: [String: Any] = ["AXSearchKey": "AXAnyTypeSearchKey", "AXSearchText": word,
                                        "AXDirection": "AXDirectionNext", "AXResultsLimit": 1, "AXImmediateDescendantsOnly": false]
        var value: AnyObject?
        let start = Date()
        let error = AXUIElementCopyParameterizedAttributeValue(web, "AXUIElementsForSearchPredicate" as CFString,
                                                               predicate as CFDictionary, &value)
        let found = (value as? [AXUIElement])?.first
        var text = ""
        if let found { text = (attr(found, kAXValueAttribute) as? String) ?? (attr(found, kAXTitleAttribute) as? String) ?? "" }
        preview[word] = ["found": found != nil, "axError": error.rawValue, "role": found.map(role) ?? "",
                         "text": String(text.prefix(80)), "seconds": Date().timeIntervalSince(start)]
    }
    result["preview"] = preview
}
let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: data, as: UTF8.self))
