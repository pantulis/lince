import AppKit
import LinceCore

/// The icon of an alias or symbolic link: its original's, with the system's arrow on it.
/// (`NSWorkspace` gives an alias to a folder the icon of a blank document.)
nonisolated enum AliasIcon {
    private static let badgeScale: CGFloat = 1.8
    private static let badgePath = "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/AliasBadgeIcon.icns"

    /// Reads the disk, so call it off the main thread. Never mounts a volume or asks anything.
    static func image(for url: URL) -> NSImage {
        let original = Aliases.original(of: url, options: [.withoutUI, .withoutMounting])
        // A broken alias, or one to a volume that isn't there: the system's icon will do.
        guard original != url, let badge = NSImage(contentsOfFile: badgePath) else {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        let icon = NSWorkspace.shared.icon(forFile: original.path)
        return NSImage(size: icon.size, flipped: false) { rect in
            icon.draw(in: rect)
            // The system's arrow is tiny at list sizes: enlarge it from the bottom-left corner.
            badge.draw(in: NSRect(x: rect.minX, y: rect.minY,
                                  width: rect.width * badgeScale, height: rect.height * badgeScale))
            return true
        }
    }
}
