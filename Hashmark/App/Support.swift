import AppKit
import HashmarkCore

/// Feedback and problem reports. Nothing is ever sent automatically: every option
/// opens a pre-filled email or GitHub page that the user reviews and sends themselves.
/// The only details included are the app version, macOS version and Mac model:
/// never document content, file names or paths. This is not connected to the
/// App Store review prompt in any way.
enum Support {
    /// Where feedback and problem reports go.
    static let email = "todd@shipyard.media"
    /// The project's home (private until launch, public afterwards).
    static let repository = URL(string: "https://github.com/shipyard-media/hashmark")!

    // MARK: Details included in reports

    static var appVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    static var macOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        var build = [CChar](repeating: 0, count: 64)
        var size = build.count
        let buildNumber = sysctlbyname("kern.osversion", &build, &size, nil, 0) == 0
            ? " (" + String(decoding: build.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self) + ")" : ""
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)\(buildNumber)"
    }

    /// The model identifier, e.g. "Mac14,15" (not a serial number or anything personal).
    static var macModel: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Unknown" }
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(decoding: model.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The three lines appended to every report.
    static func diagnostics(appVersion: String = appVersion, macOS: String = macOSVersion, model: String = macModel) -> String {
        "Hashmark \(appVersion)\nmacOS \(macOS)\nMac model: \(model)"
    }

    // MARK: Links

    static func mailURL(subject: String, body: String, to address: String = email) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        // mailto bodies need %20 for spaces (some mail apps show "+" literally).
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    static var feedbackURL: URL? {
        mailURL(subject: "Hashmark feedback", body: "\n\n\n—\n" + diagnostics())
    }

    static func issueURL(diagnostics: String = diagnostics(), crashReportRevealed: Bool = false) -> URL? {
        var components = URLComponents(url: repository.appendingPathComponent("issues/new"), resolvingAgainstBaseURL: false)
        var body = "**What happened?**\n\n\n**What did you expect?**\n\n\n**Steps to reproduce**\n\n1. \n\n---\n" + diagnostics
        if crashReportRevealed {
            body += "\n\nCrash report: drag the file Hashmark just showed in Finder into this box."
        }
        components?.queryItems = [URLQueryItem(name: "body", value: body)]
        return components?.url
    }

    // MARK: Crash reports

    /// The most recent Hashmark crash report, if there is one.
    static func latestCrashReport(in directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DiagnosticReports")) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("Hashmark") && ["ips", "crash"].contains($0.pathExtension) }
            .max { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da < db
            }
    }

    // MARK: Actions

    static func sendFeedback() {
        guard let url = feedbackURL else { return }
        NSWorkspace.shared.open(url)
    }

    static func openRepository() {
        NSWorkspace.shared.open(repository)
    }

    /// Help ▸ Report a Problem: email or a GitHub issue, with the latest crash report
    /// attached only if the user ticks the box (it's unticked by default).
    static func reportProblem() {
        let crashReport = latestCrashReport()
        let alert = NSAlert()
        alert.messageText = L10n.text("Report a Problem")
        alert.informativeText = L10n.text("Tell us what happened. Your report includes only the Hashmark version, the macOS version and your Mac model — never your documents. Nothing is sent until you send it.")
        alert.addButton(withTitle: L10n.text("Email…"))
        alert.addButton(withTitle: L10n.text("Open an Issue on GitHub"))
        alert.addButton(withTitle: L10n.text("Cancel"))
        let checkbox = NSButton(checkboxWithTitle: L10n.text("Attach the most recent Hashmark crash report"), target: nil, action: nil)
        checkbox.state = .off
        if let crashReport {
            let date = (try? crashReport.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                .map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short) } ?? ""
            checkbox.title = L10n.format("Attach the most recent crash report (%@)", date)
            alert.accessoryView = checkbox
        }
        let response = alert.runModal()
        let attach = crashReport != nil && checkbox.state == .on
        switch response {
        case .alertFirstButtonReturn:
            emailReport(attaching: attach ? crashReport : nil)
        case .alertSecondButtonReturn:
            if attach, let crashReport { NSWorkspace.shared.activateFileViewerSelecting([crashReport]) }
            if let url = issueURL(crashReportRevealed: attach) { NSWorkspace.shared.open(url) }
        default:
            break
        }
    }

    private static func emailReport(attaching crashReport: URL?) {
        let subject = L10n.text("Hashmark problem report")
        let body = L10n.text("What happened?\n\n\nWhat did you expect?\n\n\n—\n") + diagnostics()
        // A file can only be attached through Mail's compose window; otherwise use a
        // plain mailto: and show the crash report in Finder so it can be attached by hand.
        if let crashReport, let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [body, crashReport]) {
            service.recipients = [email]
            service.subject = subject
            service.perform(withItems: [body, crashReport])
            return
        }
        if let crashReport { NSWorkspace.shared.activateFileViewerSelecting([crashReport]) }
        if let url = mailURL(subject: subject, body: body) { NSWorkspace.shared.open(url) }
    }

    // MARK: About window

    /// The About panel's credits: one quiet line next to the version.
    static func aboutCredits() -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                                   .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style]
        let text = NSMutableAttributedString(string: L10n.text("Free and open source"), attributes: base)
        text.addAttribute(.link, value: repository, range: NSRange(location: 0, length: text.length))
        text.append(NSAttributedString(string: "  ·  ", attributes: base))
        let feedback = NSMutableAttributedString(string: L10n.text("Send Feedback"), attributes: base)
        if let url = feedbackURL { feedback.addAttribute(.link, value: url, range: NSRange(location: 0, length: feedback.length)) }
        text.append(feedback)
        return text
    }

    static func showAboutPanel() {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: aboutCredits()])
    }
}
