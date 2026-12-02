import AppKit
import HashmarkCore
import StoreKit
import UniformTypeIdentifiers

/// True when running under XCTest or UI tests: never show first-run prompts there.
var isRunningTests: Bool {
    let env = ProcessInfo.processInfo.environment
    return env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil || env["MDR_UI_TESTING"] == "1"
        || env["HASHMARK_SELFTEST"] != nil
}

// MARK: - Default Markdown app

/// Asks once, politely, whether Hashmark should open .md files.
enum DefaultAppPrompt {
    static let askedKey = "AskedToBeDefaultMarkdownApp"
    static let markdownType = UTType("net.daringfireball.markdown") ?? UTType(filenameExtension: "md") ?? .plainText

    static var isDefault: Bool {
        guard let handler = NSWorkspace.shared.urlForApplication(toOpen: markdownType) else { return false }
        return Bundle(url: handler)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    static func askIfNeeded(in window: NSWindow?) {
        guard !isRunningTests, !UserDefaults.standard.bool(forKey: askedKey), !isDefault, let window else { return }
        UserDefaults.standard.set(true, forKey: askedKey)
        let alert = NSAlert()
        alert.messageText = L10n.text("Open Markdown files with Hashmark?")
        alert.informativeText = L10n.text("Double-clicking a .md file will open it here. You can change this later from the Hashmark menu.")
        alert.addButton(withTitle: L10n.text("Use Hashmark"))
        alert.addButton(withTitle: L10n.text("Not Now"))
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { makeDefault() }
        }
    }

    static func makeDefault() {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: markdownType) { error in
            if let error { DispatchQueue.main.async { NSApp.presentError(error) } }
        }
    }
}

// MARK: - Review request

/// Asks for an App Store review once, only after the app was used on 10 different days.
enum ReviewPrompt {
    static let daysKey = "DaysUsed"
    static let requestedKey = "RequestedReview"
    static let requiredDays = 10

    /// Records today; returns true when it's time to ask (exactly once).
    @discardableResult
    static func recordUse(today: Date = Date(), defaults: UserDefaults = .standard) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var days = Set(defaults.stringArray(forKey: daysKey) ?? [])
        days.insert(formatter.string(from: today))
        defaults.set(Array(days.sorted().suffix(60)), forKey: daysKey)
        guard days.count >= requiredDays, !defaults.bool(forKey: requestedKey) else { return false }
        defaults.set(true, forKey: requestedKey)
        return true
    }

    static func requestIfDue() {
        #if HASHMARK_DIRECT
        return // the direct download isn't from the App Store
        #else
        guard !isRunningTests, recordUse() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if #available(macOS 15.0, *) {
                if let controller = NSApp.keyWindow?.contentViewController { AppStore.requestReview(in: controller) }
            } else {
                SKStoreReviewController.requestReview()
            }
        }
        #endif
    }
}

// MARK: - Word goals

/// Optional per-document word goals, shown in the status bar.
enum WordGoals {
    static let key = "WordGoals"

    static func goal(for url: URL?) -> Int? {
        guard let path = url?.standardizedFileURL.path,
              let goals = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] else { return nil }
        return goals[path]
    }

    static func setGoal(_ goal: Int?, for url: URL) {
        var goals = (UserDefaults.standard.dictionary(forKey: key) as? [String: Int]) ?? [:]
        goals[url.standardizedFileURL.path] = (goal ?? 0) > 0 ? goal : nil
        UserDefaults.standard.set(goals, forKey: key)
    }
}

// MARK: - Open Folder

enum FolderOpener {
    /// The file to show when a folder is opened: README first, then index, then the first markdown file.
    static func preferredDocument(in folder: URL) -> URL? {
        let files = QuickOpenIndex.markdownFiles(in: [folder])
        let topLevel = files.filter { $0.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL }
        for name in ["readme", "index"] {
            if let match = topLevel.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == name }) { return match }
        }
        let sorted = (topLevel.isEmpty ? files : topLevel).sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        return sorted.first
    }

    static func chooseAndOpen() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.text("Open Folder")
        panel.message = L10n.text("Choose a folder of Markdown files")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        open(folder)
    }

    /// Opens the folder's preferred document with the Files sidebar; `completion` gets the
    /// document (nil if none was opened).
    static func open(_ folder: URL, completion: ((NSDocument?) -> Void)? = nil) {
        var target = preferredDocument(in: folder)
        if target == nil {
            let alert = NSAlert()
            alert.messageText = L10n.format("No Markdown files in “%@”", folder.lastPathComponent)
            alert.informativeText = L10n.text("Create a README.md there to get started?")
            alert.addButton(withTitle: L10n.text("Create README.md"))
            alert.addButton(withTitle: L10n.text("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { completion?(nil); return }
            let readme = folder.appendingPathComponent("README.md")
            do {
                try "# \(folder.lastPathComponent)\n\n".write(to: readme, atomically: true, encoding: .utf8)
            } catch {
                NSApp.presentError(error)
                completion?(nil)
                return
            }
            target = readme
        }
        guard let target else { completion?(nil); return }
        SandboxAccess.remember(folder)
        SandboxAccess.begin(target)
        NSDocumentController.shared.openDocument(withContentsOf: target, display: true) { document, _, error in
            if let error { NSApp.presentError(error) }
            (document as? MarkdownDocument)?.mainController?.showFiles(nil)
            completion?(document)
        }
    }
}
