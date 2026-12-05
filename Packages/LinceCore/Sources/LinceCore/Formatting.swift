import Foundation

public enum Format {
    public static func size(_ bytes: Int64?) -> String {
        guard let bytes else { return "--" }
        if bytes == 0 { return "Zero bytes" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Finder-style dates: "Today at 10:42", "Yesterday at 18:05", "2 Oct 2026 at 11:30".
    /// With `relative` false, today and yesterday get their full date too.
    public static func date(_ date: Date?, relative: Bool = true) -> String {
        guard let date else { return "--" }
        return FinderDateStyle(relative: relative).format(date)
    }

    public static func longDate(_ date: Date?) -> String {
        guard let date else { return "--" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

public struct FinderDateStyle: FormatStyle {
    public var relative: Bool

    public init(relative: Bool = true) {
        self.relative = relative
    }

    public func format(_ value: Date) -> String {
        if relative {
            let cal = Calendar.current
            let time = value.formatted(date: .omitted, time: .shortened)
            if cal.isDateInToday(value) { return "Today at \(time)" }
            if cal.isDateInYesterday(value) { return "Yesterday at \(time)" }
        }
        return value.formatted(date: .abbreviated, time: .shortened)
    }
}

/// Sizes of the file list's rows.
public enum ListMetrics {
    /// Tall enough for the icon and for a line of text, with breathing room: 24 pt for the
    /// default 13 pt text and 16 pt icons, 40 pt with 32 pt icons.
    public static func rowHeight(textSize: Double, iconSize: Double) -> Double {
        max(iconSize + 8, (textSize + 11).rounded())
    }
}
