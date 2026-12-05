import Foundation
import Testing
@testable import FitnessTracker

@Suite("TabSelection")
@MainActor
struct TabSelectionTests {
    private func makeDefaults(_ name: String = #function) throws -> UserDefaults {
        let suite = "TabSelectionTests.\(name)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test("Progress opens on History the first time, listed before Overview")
    func defaultsToHistory() throws {
        #expect(TabSelection(defaults: try makeDefaults()).progressSection == .history)
        #expect(ProgressSection.allCases.map(\.title) == ["History", "Overview"])
    }

    @Test("selecting a Progress section switches tab and is remembered between launches")
    func remembersSection() throws {
        let defaults = try makeDefaults()
        let selection = TabSelection(defaults: defaults)
        selection.selectProgress(.overview)
        #expect(selection.current == .progress)
        #expect(selection.progressSection == .overview)

        #expect(TabSelection(defaults: defaults).progressSection == .overview)
    }
}
