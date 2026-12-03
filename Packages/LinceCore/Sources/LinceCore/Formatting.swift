import Foundation

public enum Format {
    public static func size(_ bytes: Int64?) -> String {
        guard let bytes else { return "--" }
        if bytes == 0 { return "Zero bytes" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Finder-style relative dates: "Today at 10:42", "Yesterday at 18:05", "2 Oct 2026 at 11:30".
    public static func date(_ date: Date?) -> String {
        guard let date else { return "--" }
        return FinderDateStyle().format(date)
    }

    public static func longDate(_ date: Date?) -> String {
        guard let date else { return "--" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

public struct FinderDateStyle: FormatStyle {
    public init() {}

    public func format(_ value: Date) -> String {
        let cal = Calendar.current
        let time = value.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(value) { return "Today at \(time)" }
        if cal.isDateInYesterday(value) { return "Yesterday at \(time)" }
        return value.formatted(date: .abbreviated, time: .shortened)
    }
}
