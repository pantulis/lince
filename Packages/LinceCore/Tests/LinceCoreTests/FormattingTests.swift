import Foundation
@testable import LinceCore
import Testing

struct FormattingTests {
    @Test func relativeDates() {
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        let older = Calendar.current.date(byAdding: .day, value: -30, to: now)!
        #expect(Format.date(now).hasPrefix("Today at "))
        #expect(Format.date(yesterday).hasPrefix("Yesterday at "))
        #expect(Format.date(older) == older.formatted(date: .abbreviated, time: .shortened))
    }

    @Test func absoluteDates() {
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        #expect(Format.date(now, relative: false) == now.formatted(date: .abbreviated, time: .shortened))
        #expect(Format.date(yesterday, relative: false) == yesterday.formatted(date: .abbreviated, time: .shortened))
        #expect(Format.date(nil, relative: false) == "--")
    }

    @Test func rowHeights() {
        #expect(ListMetrics.rowHeight(textSize: 13, iconSize: 16) == 24)   // today's list
        #expect(ListMetrics.rowHeight(textSize: 10, iconSize: 16) == 24)
        #expect(ListMetrics.rowHeight(textSize: 16, iconSize: 16) == 27)
        #expect(ListMetrics.rowHeight(textSize: 13, iconSize: 32) == 40)
        #expect(ListMetrics.rowHeight(textSize: 16, iconSize: 32) == 40)
    }
}
