import Foundation
import Testing
@testable import LinceCore

@Suite struct SessionTests {
    @Test func readsASingleWindowSessionFromEarlierVersions() throws {
        let old = """
        {"selectedIndex": 1, "tabs": [
          {"path": "/a", "back": [], "forward": [], "selection": [], "expanded": []},
          {"path": "/b", "back": ["/a"], "forward": [], "selection": ["/b/x"], "expanded": [], "topVisible": "/b/x"}
        ]}
        """
        let state = try JSONDecoder().decode(SessionState.self, from: Data(old.utf8))
        #expect(state.windows.count == 1)
        #expect(state.windows[0].selectedIndex == 1)
        #expect(state.windows[0].tabs.map(\.path) == ["/a", "/b"])
        #expect(state.windows[0].tabs[1].selection == ["/b/x"])
        #expect(state.windows[0].frame == nil)
        #expect(state.windows[0].sidebarVisible == nil)
    }

    @Test func keepsSeveralWindowsAndTheirLayouts() throws {
        let state = SessionState(windows: [
            .init(tabs: [.init(path: "/a")], selectedIndex: 0, frame: "0 0 800 600", sidebarVisible: false,
                  inspectorVisible: true, favoritesBarVisible: false, sidebarWidth: 200, inspectorWidth: 300),
            .init(tabs: [.init(path: "/b"), .init(path: "/c")], selectedIndex: 1),
        ])
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(SessionState.self, from: data) == state)
    }

    @Test func rejectsAFileWithNeitherFormat() {
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(SessionState.self, from: Data("{}".utf8))
        }
    }
}
