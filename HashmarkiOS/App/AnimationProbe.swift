import UIKit
import WebKit
import os

/// UI tests only (with MainThreadWatchdog): every 5 seconds, logs which layers in the app's windows
/// have animations running (class, keys, duration, repeat count), at public privacy. XCTest waits
/// for the app's animations to finish before each tap; when it times out ("App animations
/// complete notification not received"), this says what was still animating.
enum AnimationProbe {
    private static let log = Logger(subsystem: "com.toddw.Hashmark", category: "animations")
    private static var timer: Timer?
    /// The preview, whose loading state is logged with the animations.
    static weak var webView: WKWebView?

    static func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in report() }
    }

    private static func report() {
        if let web = webView {
            log.notice("PREVIEW isLoading \(web.isLoading, privacy: .public), progress \(web.estimatedProgress, privacy: .public), hidden \(web.isHidden, privacy: .public), find navigator \(web.findInteraction?.isFindNavigatorVisible ?? false, privacy: .public)")
        }
        var found: [String] = []
        var windows = 0
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                windows += 1
                collect(window.layer, owner: String(describing: type(of: window)), into: &found)
            }
        }
        guard !found.isEmpty else { return }
        log.notice("ANIMATING \(found.count, privacy: .public) layers in \(windows, privacy: .public) windows: \(found.prefix(12).joined(separator: " | "), privacy: .public)")
    }

    private static func collect(_ layer: CALayer, owner: String, into found: inout [String]) {
        if let keys = layer.animationKeys(), !keys.isEmpty {
            let details = keys.compactMap { key -> String? in
                guard let animation = layer.animation(forKey: key) else { return nil }
                let repeats = animation.repeatCount == .infinity ? "forever" : String(animation.repeatCount)
                return "\(key)(\(type(of: animation)), \(animation.duration) s, repeat \(repeats))"
            }
            let name = layer.delegate.map { String(describing: type(of: $0)) } ?? String(describing: type(of: layer))
            found.append("\(owner)>\(name): \(details.joined(separator: ", "))")
        }
        for sub in layer.sublayers ?? [] { collect(sub, owner: owner, into: &found) }
    }
}
