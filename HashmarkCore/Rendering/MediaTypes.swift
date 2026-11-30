import Foundation

/// File extensions the preview treats as images and videos (shared with the Quick Look extensions).
public enum MediaTypes {
    public static let image: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff", "ico", "heic", "heif", "avif", "svg",
    ]
    public static let video: Set<String> = ["mp4", "m4v", "mov", "webm"]
}
