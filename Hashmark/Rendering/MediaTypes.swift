import Foundation

/// File extensions the preview treats as images and videos (shared with the Quick Look extensions).
enum MediaTypes {
    static let image: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff", "ico", "heic", "heif", "avif", "svg",
    ]
    static let video: Set<String> = ["mp4", "m4v", "mov", "webm"]
}
