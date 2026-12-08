import Foundation
import Testing
@testable import ThruFlow

struct TaskTitleSuggestionBuilderTests {
    private let builder = TaskTitleSuggestionBuilder()

    @Test func ranksPrefixMatchesBeforeSubstringMatches() {
        let area = Area(name: "日本語", type: .neutral)
        let recentSubstring = Todo(
            title: "毎日日本語",
            area: area,
            updatedAt: Date(timeIntervalSince1970: 300)
        )
        let olderPrefix = Todo(
            title: "日本へ行く",
            area: area,
            updatedAt: Date(timeIntervalSince1970: 100)
        )

        let suggestions = builder.suggestions(
            query: "日",
            todos: [recentSubstring, olderPrefix], areaID: area.id
        )

        #expect(suggestions.map { $0.title } == ["日本へ行く", "毎日日本語"])
    }

    @Test func deduplicatesTitlesAndRanksFrequentUseFirst() {
        let area = Area(name: "学習", type: .neutral)
        let japaneseOlder = Todo(
            title: "日本語",
            area: area,
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let japaneseNewer = Todo(
            title: "  日本語  ",
            area: area,
            updatedAt: Date(timeIntervalSince1970: 300)
        )
        let japanTrip = Todo(
            title: "日本へ",
            area: area,
            updatedAt: Date(timeIntervalSince1970: 400)
        )

        let suggestions = builder.suggestions(
            query: "日",
            todos: [japanTrip, japaneseOlder, japaneseNewer], areaID: area.id
        )

        #expect(suggestions.map { $0.title } == ["日本語", "日本へ"])
        #expect(suggestions.first?.usageCount == 2)
    }

    @Test func ignoresDeletedEmptyExactAndExcludedTasks() {
        let area = Area(name: "学習", type: .neutral)
        let current = Todo(title: "日本語会話", area: area)
        let exact = Todo(title: "日", area: area)
        let empty = Todo(title: "   ", area: area)
        let deleted = Todo(title: "日本史", area: area, deletedAt: .now)
        let match = Todo(title: "日本へ", area: area)

        let suggestions = builder.suggestions(
            query: "日",
            todos: [current, exact, empty, deleted, match], areaID: area.id,
            excludingTodoID: current.id
        )

        #expect(suggestions.map { $0.title } == ["日本へ"])
    }

    @Test func matchesCaseWidthAndDiacriticsAndHonorsLimit() {
        let area = Area(name: "Language", type: .neutral)
        let todos = [
            Todo(title: "Résumé practice", area: area),
            Todo(title: "RESUME review", area: area),
            Todo(title: "Resume notes", area: area),
        ]

        let suggestions = builder.suggestions(query: "resume", todos: todos, areaID: area.id, limit: 2)

        #expect(suggestions.count == 2)
        #expect(suggestions.allSatisfy { $0.title.lowercased().contains("r") })
    }

    @Test func blankMemoQuerySuggestsHistoryWithoutChangingComposerDefault() {
        let area = Area(name: "Work", type: .neutral)
        let current = Todo(title: "Current", area: area)
        let frequentOlder = Todo(title: "Review", area: area, updatedAt: Date(timeIntervalSince1970: 100))
        let frequentNewer = Todo(title: "  REVIEW  ", area: area, updatedAt: Date(timeIntervalSince1970: 200))
        let recent = Todo(title: "Write", area: area, updatedAt: Date(timeIntervalSince1970: 300))
        let old = Todo(title: "Plan", area: area, updatedAt: Date(timeIntervalSince1970: 50))
        let deleted = Todo(title: "Deleted", area: area, deletedAt: .now)
        let empty = Todo(title: " \n ", area: area)
        let todos = [current, recent, frequentOlder, frequentNewer, old, deleted, empty]

        #expect(builder.suggestions(query: " \n ", todos: todos, areaID: area.id).isEmpty)
        let suggestions = builder.suggestions(
            query: " \n ", todos: todos, areaID: area.id, excludingTodoID: current.id,
            limit: 3, allowsEmptyQuery: true
        )
        #expect(suggestions.map(\.title) == ["REVIEW", "Write", "Plan"])
        #expect(suggestions.first?.usageCount == 2)
        #expect(builder.suggestions(query: "", todos: todos, areaID: area.id, limit: 0, allowsEmptyQuery: true).isEmpty)
    }

    @Test func memoQueryKeepsTypedMatchingAndExactTitleExclusion() {
        let area = Area(name: "Work", type: .neutral)
        let exact = Todo(title: "Review", area: area)
        let match = Todo(title: "Review notes", area: area)
        let unrelated = Todo(title: "Write", area: area)

        let suggestions = builder.suggestions(
            query: "review", todos: [exact, match, unrelated], areaID: area.id,
            limit: 3, allowsEmptyQuery: true
        )
        #expect(suggestions.map(\.title) == ["Review notes"])
    }

    @Test func filtersByAreaBeforeDeduplicatingRankingAndLimiting() {
        let area = Area(name: "Work", type: .neutral)
        let other = Area(name: "Work", type: .neutral)
        let local = Todo(title: "Review notes", area: area, updatedAt: Date(timeIntervalSince1970: 100))
        let localRecent = Todo(title: "Review plan", area: area, updatedAt: Date(timeIntervalSince1970: 200))
        let foreign = [
            Todo(title: "REVIEW NOTES", area: other, updatedAt: Date(timeIntervalSince1970: 500)),
            Todo(title: "Review notes", area: other, updatedAt: Date(timeIntervalSince1970: 600)),
            Todo(title: "Review foreign", area: other, updatedAt: Date(timeIntervalSince1970: 700)),
        ]

        let suggestions = builder.suggestions(
            query: "review", todos: [local, localRecent] + foreign, areaID: area.id, limit: 2
        )

        #expect(suggestions.map(\.title) == ["Review plan", "Review notes"])
        #expect(suggestions.allSatisfy { $0.usageCount == 1 })
        #expect(suggestions.last?.lastUsedAt == local.updatedAt)
    }

    @Test func emptyMemoHistoryStaysWithinAreaAndExcludesCurrentTask() {
        let area = Area(name: "Work", type: .neutral)
        let other = Area(name: "Study", type: .neutral)
        let current = Todo(title: "Current", area: area)
        let match = Todo(title: "Local history", area: area)
        let foreign = Todo(title: "Foreign history", area: other)
        let orphan = Todo(title: "Orphan history", area: area)
        orphan.area = nil

        let suggestions = builder.suggestions(
            query: "", todos: [current, match, foreign, orphan], areaID: area.id,
            excludingTodoID: current.id, limit: 3, allowsEmptyQuery: true
        )

        #expect(suggestions.map(\.title) == ["Local history"])
    }

    @Test func matchesAreaIdentityRatherThanNameOrObjectInstance() {
        let area = Area(name: "Work", type: .neutral)
        let equivalentArea = Area(name: "Renamed", type: .neutral)
        equivalentArea.id = area.id
        let sameName = Area(name: "Work", type: .neutral)
        let match = Todo(title: "Review local", area: equivalentArea)
        let foreign = Todo(title: "Review foreign", area: sameName)

        #expect(builder.suggestions(
            query: "review", todos: [match, foreign], areaID: area.id
        ).map(\.title) == ["Review local"])
    }

    @Test func canonicalInboxDoesNotIncludeDuplicateInboxOrOrphanHistory() {
        let inbox = DefaultAreas.makeTaskInbox(now: Date(timeIntervalSince1970: 100))
        let duplicateInbox = DefaultAreas.makeTaskInbox(now: Date(timeIntervalSince1970: 200))
        let other = Area(name: "Work", type: .neutral)
        let match = Todo(title: "Review inbox", area: inbox)
        let duplicate = Todo(title: "Review duplicate inbox", area: duplicateInbox)
        let foreign = Todo(title: "Review work", area: other)
        let orphan = Todo(title: "Review orphan", area: inbox)
        orphan.area = nil
        let todos = [match, duplicate, foreign, orphan]
        let effectiveAreaID = DefaultAreas.existingTaskInbox(in: [duplicateInbox, other, inbox])?.id

        #expect(effectiveAreaID == inbox.id)
        #expect(builder.suggestions(
            query: "review", todos: todos, areaID: effectiveAreaID
        ).map(\.title) == ["Review inbox"])
        #expect(builder.suggestions(query: "review", todos: todos, areaID: nil).isEmpty)
        #expect(builder.suggestions(
            query: "", todos: todos, areaID: nil, allowsEmptyQuery: true
        ).isEmpty)
    }
}
