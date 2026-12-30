import DBCore
import DBSQL
import XCTest

@testable import DBGrid

/// A table held as its keys, read the way a server reads a page request.
private actor KeyedLoader: GridDataLoader {
    private(set) var keys: [Int64]
    private(set) var requests: [PageRequest] = []
    private var failure: (any Error)?
    private var delay: Duration?

    init(keys: [Int64]) { self.keys = keys }

    func delete(_ range: ClosedRange<Int64>) { keys.removeAll { range.contains($0) } }
    func insert(_ key: Int64) { keys = (keys + [key]).sorted() }
    func setFailure(_ error: (any Error)?) { failure = error }
    func setDelay(_ delay: Duration?) { self.delay = delay }

    func loadPage(_ request: PageRequest) async throws -> LoadedPage {
        requests.append(request)
        if let delay { try await Task.sleep(for: delay) }
        if let failure { throw failure }
        let page: [Int64]
        switch request.cursor {
        case let .after(.int(key)): page = Array(keys.filter { $0 > key }.prefix(1_000))
        case let .from(.int(key)): page = Array(keys.filter { $0 >= key }.prefix(1_000))
        case let .before(.int(key)): page = keys.filter { $0 < key }.suffix(1_000)
        case let .end(rows): page = keys.suffix(rows)
        default: page = Array(keys.dropFirst(request.page * 1_000).prefix(1_000))
        }
        return LoadedPage(columns: FixtureLoader.columns, rows: page.map { [.int($0), .string("row \($0)")] })
    }

    private(set) var counts = 0
    func exactCount(filter: [FilterRule]) async throws -> Int64 {
        counts += 1
        if let delay { try await Task.sleep(for: delay) }
        return Int64(keys.count)
    }
}

/// A table tab deep in a large table reads by key, not by counting past every row before
/// the page (SPEC §12.7).
@MainActor
final class DeepPagerTests: XCTestCase {
    /// 100 pages, the last of 760 rows, with ids 1...
    private func makeModel(kind: DBValueKind = .int) -> (GridModel, KeyedLoader) {
        let loader = KeyedLoader(keys: Array(1 ... 99_760))
        let model = GridModel(
            source: .table(TableRef(database: "app", schema: "public", name: "big")),
            dialect: .postgresql, loader: loader, identityColumns: ["id"], identityKind: kind)
        model.isPaged = true
        return (model, loader)
    }

    private func ids(_ model: GridModel) -> [Int64] {
        (0 ..< model.rowCount).compactMap {
            if case let .int(id) = model.loadedRow($0)?.first { id } else { nil }
        }
    }

    func testTheLastPageIsReadFromTheEnd() async {
        let (model, loader) = makeModel()
        await model.load(page: 0)
        await model.goToLastPage(total: 99_760)

        let last = await loader.requests.last
        XCTAssertEqual(last?.cursor, .end(rows: 760))
        XCTAssertEqual(ids(model), Array(99_001 ... 99_760))
        XCTAssertEqual(model.pageRange, 99_001 ... 99_760)
        XCTAssertFalse(model.hasNextPage)
        XCTAssertEqual(model.pageStrategy, .keyset(column: "id"))
    }

    /// Page 1,000 of exactly 1,000 pages is full, and still the last.
    func testAFullLastPageHasNoNext() async {
        let (model, loader) = makeModel()
        await loader.delete(99_001 ... 99_760)
        await model.goToLastPage(total: 99_000)
        XCTAssertEqual(ids(model), Array(98_001 ... 99_000))
        XCTAssertFalse(model.hasNextPage)
    }

    /// The read after every write: it starts at the page's own first key.
    func testRereadingAndRefreshingStartFromThePagesFirstKey() async {
        let (model, loader) = makeModel()
        await model.goToLastPage(total: 99_760)
        await loader.insert(99_761)

        await model.rereadRows()
        var last = await loader.requests.last
        XCTAssertEqual(last?.cursor, .from(.int(99_001)))
        XCTAssertEqual(ids(model), Array(99_001 ... 99_761), "a row added on the last page is shown")

        await model.reload()
        last = await loader.requests.last
        XCTAssertEqual(last?.cursor, .from(.int(99_001)))
        XCTAssertEqual(model.pageOffset, 99)
    }

    func testPreviousAndNextContinueFromTheRowsShown() async {
        let (model, loader) = makeModel()
        await model.goToLastPage(total: 99_760)
        await model.goToPage(98)
        XCTAssertEqual(ids(model), Array(98_001 ... 99_000))
        XCTAssertTrue(model.hasNextPage)
        await model.goToPage(99)
        XCTAssertEqual(ids(model), Array(99_001 ... 99_760))
        let cursors = await loader.requests.map(\.cursor)
        XCTAssertEqual(cursors, [.end(rows: 760), .before(.int(99_001)), .after(.int(99_000))])
    }

    /// Next pressed twice: the second waits for the first page's last key.
    func testASecondNextWaitsForTheFirstRatherThanCountingRows() async {
        let (model, loader) = makeModel()
        await model.goToPage(60)
        await loader.setDelay(.milliseconds(50))
        async let first: Void = model.goToPage(61)
        while await loader.requests.count < 2 { await Task.yield() }
        async let second: Void = model.goToPage(62)
        _ = await (first, second)

        XCTAssertEqual(ids(model), Array(62_001 ... 63_000))
        let cursors = await loader.requests.dropFirst().map(\.cursor)
        XCTAssertEqual(cursors, [.after(.int(61_000)), .after(.int(62_000))])
    }

    /// A sort chosen while a Next is waiting is the newer wish.
    func testASortWhileANextWaitsWins() async {
        let (model, loader) = makeModel()
        await model.goToPage(60)
        await loader.setDelay(.milliseconds(50))
        async let first: Void = model.goToPage(61)
        while await loader.requests.count < 2 { await Task.yield() }
        async let second: Void = model.goToPage(62)
        await Task.yield()
        await model.setSort([PagePlanner.SortTerm(column: "name", ascending: true)])
        _ = await (first, second)
        XCTAssertEqual(model.pageOffset, 0)
    }

    /// A failed read is tried again at the same place.
    func testRefreshAfterAFailedReadAsksForTheSamePlace() async {
        let (model, loader) = makeModel()
        await loader.setFailure(DBError.notConnected)
        await model.goToLastPage(total: 99_760)
        XCTAssertNotNil(model.lastError)
        await loader.setFailure(nil)
        await model.reload()
        XCTAssertNil(model.lastError)
        XCTAssertEqual(ids(model), Array(99_001 ... 99_760))
    }

    func testPreviousFromAPageWhoseRowsWereAllDeleted() async {
        let (model, loader) = makeModel()
        await model.goToLastPage(total: 99_760)
        await loader.delete(99_001 ... 99_760)
        await model.rereadRows()
        XCTAssertEqual(model.rowCount, 0)
        await model.goToPage(98)
        XCTAssertEqual(ids(model), Array(98_001 ... 99_000))
    }

    /// Most rows before the page are gone, so the page number no longer describes what
    /// the cursor finds: the page is counted from the start, as the number says.
    func testAShortPreviousPageIsCountedFromTheStart() async {
        let (model, loader) = makeModel()
        await model.goToLastPage(total: 99_760)
        await loader.delete(500 ... 99_000)
        await model.goToPage(98)
        let last = await loader.requests.last
        XCTAssertNil(last?.cursor)
        XCTAssertEqual(last?.page, 98)
        XCTAssertEqual(model.pageStrategy, .offset)
    }

    func testAKeyOrSortThatCannotCarryACursorKeepsOffset() async {
        let (uuid, uuidLoader) = makeModel(kind: .uuid)
        await uuid.goToLastPage(total: 99_760)
        await uuid.rereadRows()
        let uuidCursors = await uuidLoader.requests.map(\.cursor)
        XCTAssertEqual(uuidCursors, [nil, nil])
        XCTAssertEqual(ids(uuid), Array(99_001 ... 99_760))

        let (sorted, sortedLoader) = makeModel()
        await sorted.goToLastPage(total: 99_760)
        await sorted.setSort([PagePlanner.SortTerm(column: "name", ascending: true)])
        await sorted.goToLastPage(total: 99_760)
        let last = await sortedLoader.requests.last
        XCTAssertNil(last?.cursor)
        XCTAssertEqual(last?.page, 99)
    }

    func testACountGoesWithTheFilterItWasMadeUnder() async {
        let (model, _) = makeModel()
        let total = await model.exactRowCount()
        XCTAssertEqual(total, 99_760)
        XCTAssertEqual(model.matchingTotal, 99_760)

        await model.setSort([PagePlanner.SortTerm(column: "name", ascending: true)])
        XCTAssertEqual(model.matchingTotal, 99_760, "a sort matches the same rows")

        await model.setFilter([FilterRule(column: "name", op: .contains, values: [.string("row")])])
        XCTAssertNil(model.matchingTotal)
    }

    /// The count of the old filter answers after the new one is in place.
    func testACountOvertakenByAFilterIsDropped() async {
        let (model, loader) = makeModel()
        await loader.setDelay(.milliseconds(50))
        async let counting = model.exactRowCount()
        while await loader.counts == 0 { await Task.yield() }
        await model.setFilter([FilterRule(column: "name", op: .contains, values: [.string("row")])])
        let total = await counting
        XCTAssertNil(total)
        XCTAssertNil(model.matchingTotal)
    }

    // MARK: - The total follows the rows

    /// As reported: two rows arrived after the count, and the bar read "19503760 of 19503758".
    func testRowsAddedByOthersOnTheLastPageMoveTheTotal() async {
        let (model, loader) = makeModel()
        await model.goToLastPage(total: 99_760)
        await loader.insert(99_761)
        await loader.insert(99_762)
        await model.rereadRows()
        XCTAssertEqual(model.pageRange, 99_001 ... 99_762)
        XCTAssertEqual(model.matchingTotal, 99_762)

        await loader.delete(99_501 ... 99_762)
        await model.rereadRows()
        XCTAssertEqual(model.matchingTotal, 99_500)
    }

    /// The last page filled up and more followed: the old total would keep Next off.
    func testATotalTheRowsHavePassedIsDropped() async {
        let (model, loader) = makeModel()
        _ = await model.exactRowCount()
        await model.goToLastPage(total: 99_760)
        for key in Int64(99_761) ... 100_100 { await loader.insert(key) }
        await model.rereadRows()
        XCTAssertEqual(model.rowCount, 1_000)
        XCTAssertNil(model.matchingTotal)
        XCTAssertTrue(model.hasNextPage)
    }

    func testAnEmptyPageWhereRowsWereCountedDropsTheTotal() async {
        let (model, loader) = makeModel()
        _ = await model.exactRowCount()
        await model.goToLastPage(total: 99_760)
        await loader.delete(99_001 ... 99_760)
        await model.rereadRows()
        XCTAssertNil(model.matchingTotal)
    }

    func testAShortFirstPageIsATotalEvenWhenEmpty() async {
        let (model, loader) = makeModel()
        await loader.delete(11 ... 99_760)
        await model.load(page: 0)
        XCTAssertEqual(model.matchingTotal, 10)
        await loader.delete(1 ... 10)
        await model.rereadRows()
        XCTAssertEqual(model.matchingTotal, 0)
    }

    /// On a page that is not the last, only the write itself says how many rows there are.
    func testACommitMovesTheTotalOfAWholeTable() async throws {
        let (model, _) = makeModel()
        await model.load(page: 0)
        _ = await model.exactRowCount()
        model.markDeleted(rows: [0, 1, 2])
        _ = try await model.commitRecordingRevert(using: ScriptedRunner())
        XCTAssertEqual(model.matchingTotal, 99_757)

        model.setValue(.string("x"), row: 5, column: 1)
        _ = try await model.commitRecordingRevert(using: ScriptedRunner())
        XCTAssertEqual(model.matchingTotal, 99_757, "an update moves no row")

        model.noteWritten([.insert, .insert, .insert])
        XCTAssertEqual(model.matchingTotal, 99_760, "put back")
    }

    func testARefusedCommitLeavesTheTotal() async {
        let (model, _) = makeModel()
        await model.load(page: 0)
        _ = await model.exactRowCount()
        model.markDeleted(rows: [0])
        _ = try? await model.commitRecordingRevert(using: ScriptedRunner(failAt: 0))
        XCTAssertEqual(model.matchingTotal, 99_760)
    }

    /// A written row may no longer match the filter, so the total is not guessed at.
    func testAWriteUnderAFilterDropsTheTotal() async {
        let (model, _) = makeModel()
        await model.setFilter([FilterRule(column: "name", op: .contains, values: [.string("row")])])
        _ = await model.exactRowCount()
        XCTAssertNotNil(model.matchingTotal)
        model.noteWritten([.update])
        XCTAssertNil(model.matchingTotal)
    }

    /// A filter changes what every page holds, so no cursor outlives it.
    func testAFilterForgetsTheCursor() async {
        let (model, loader) = makeModel()
        await model.goToLastPage(total: 99_760)
        await model.setFilter([FilterRule(column: "name", op: .contains, values: [.string("row")])])
        XCTAssertEqual(model.pageOffset, 0)
        let last = await loader.requests.last
        XCTAssertNil(last?.cursor)
    }
}
