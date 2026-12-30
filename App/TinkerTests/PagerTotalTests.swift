import DBCore
import DBGrid
import DBSQL
import DBSQLite
import XCTest

@testable import Tinker

/// The total in a table tab's status bar, and the Next button that relies on it, after the
/// filter changes. On a SQLite file of its own; no server is reached.
@MainActor
final class PagerTotalTests: XCTestCase {
    private var directory: URL!
    private var environment: AppEnvironment!
    private var controller: TableTabController!
    private var config: ConnectionConfig!

    /// 3,500 rows: `small` is 1 on the first 1,500 of them.
    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("tinker-pager-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        environment = AppEnvironment(
            secrets: EphemeralSecretStore(), storePath: directory.appendingPathComponent("store.sqlite").path)
        await environment.load()
        config = ConnectionConfig(
            name: "pager-test", dialect: .sqlite, host: "", port: 0, user: "",
            database: directory.appendingPathComponent("data.sqlite").path,
            options: [SQLiteDriver.OptionKey.createIfMissing: "true"])
        await environment.save(config)
        let session = try XCTUnwrap(environment.session(for: config.id))
        _ = try await session.connect()
        try await session.withLease { connection in
            _ = try await connection.executeCollecting("CREATE TABLE items (id INTEGER PRIMARY KEY, small INTEGER)")
            _ = try await connection.executeCollecting(
                """
                WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 3500)
                INSERT INTO items SELECT i, i <= 1500 FROM n
                """)
        }
        controller = TableTabController(
            table: TableRef(database: "main", schema: "main", name: "items"), connectionID: config.id,
            dialect: .sqlite, environment: environment)
        await controller.start()
    }

    override func tearDown() async throws {
        controller = nil
        environment = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func small(_ value: Int64) -> [FilterRule] {
        [FilterRule(column: "small", op: .equal, values: [.int(value)])]
    }

    /// From a small total to more rows: Next was off with a page still to come.
    func testClearingAFilterTurnsNextBackOn() async {
        await controller.applyFilter([FilterRule(column: "id", op: .lessOrEqual, values: [.int(10)])])
        await controller.goToLastPage()
        XCTAssertEqual(controller.exactTotal, 10)
        XCTAssertTrue(controller.statusText.contains("of 10"), controller.statusText)

        await controller.applyFilter([])
        XCTAssertNil(controller.exactTotal)
        XCTAssertTrue(controller.canGoForward)
        XCTAssertFalse(controller.statusText.contains("of 10 "), controller.statusText)
    }

    /// From the whole table to fewer rows: the old total stayed in the status bar.
    func testAFilterDropsTheOldTotalAndLastCountsAgain() async {
        await controller.goToLastPage()
        XCTAssertEqual(controller.exactTotal, 3_500)
        XCTAssertEqual(controller.currentPage, 4)
        XCTAssertFalse(controller.canGoForward)

        await controller.applyFilter(small(1))
        XCTAssertEqual(controller.currentPage, 1)
        XCTAssertFalse(controller.statusText.contains("3500"), controller.statusText)
        XCTAssertTrue(controller.canGoForward)

        await controller.goToLastPage()
        XCTAssertEqual(controller.exactTotal, 1_500)
        XCTAssertEqual(controller.currentPage, 2)
        XCTAssertFalse(controller.canGoForward)
        XCTAssertTrue(controller.statusText.contains("of 1500"), controller.statusText)
    }

    private func run(_ sql: String) async throws {
        let session = try XCTUnwrap(environment.session(for: config.id))
        try await session.withLease { _ = try await $0.executeCollecting(sql) }
    }

    /// Rows someone else adds or deletes: seen on the last page at the next read, and on
    /// another page the old total goes with a refresh.
    func testARefreshFollowsRowsOthersAddAndDelete() async throws {
        await controller.goToLastPage()
        try await run("INSERT INTO items VALUES (3501, 0), (3502, 0)")
        await controller.refresh()
        XCTAssertTrue(controller.statusText.hasPrefix("Rows 3001–3502 • of 3502"), controller.statusText)

        await controller.goToFirstPage()
        XCTAssertEqual(controller.exactTotal, 3_502)
        try await run("DELETE FROM items WHERE id > 3000")
        await controller.refresh()
        XCTAssertNil(controller.exactTotal)
        XCTAssertFalse(controller.statusText.contains("3502"), controller.statusText)
    }

    /// A row deleted from the first page, and Undo, each move the total without a count.
    func testADeleteAndItsUndoMoveTheTotal() async throws {
        await controller.goToLastPage()
        await controller.goToFirstPage()
        let model = try XCTUnwrap(controller.model)
        model.markDeleted(rows: [0])
        let refusal = await controller.commit()
        XCTAssertNil(controller.errorText, refusal ?? "")
        XCTAssertEqual(controller.exactTotal, 3_499)
        XCTAssertTrue(controller.statusText.contains("of 3499"), controller.statusText)

        controller.revertLastWrite()
        for _ in 0 ..< 500 where controller.exactTotal != 3_500 || controller.isWriting {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(controller.exactTotal, 3_500)
        XCTAssertTrue(controller.statusText.contains("of 3500"), controller.statusText)
    }

    /// A query tab's last page used to give its own rows as the total: "3001–3500 of 500".
    func testAQueryTabsTotalFollowsItsRowsToo() async throws {
        let query = QueryTabController(connectionID: config.id, dialect: .sqlite, environment: environment)
        query.sql = "SELECT id, small FROM items ORDER BY id"
        query.caretOffset = 0
        query.run(all: true)
        for _ in 0 ..< 500 where query.isRunning || query.results.first?.grid == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        for _ in 0 ..< 3 { await query.goToNextPage() }
        XCTAssertEqual(query.results.first?.exactTotal, 3_500)
        XCTAssertEqual(query.results.first?.message?.hasPrefix("Rows 3001–3500 of 3500"), true)
        XCTAssertFalse(query.canGoForward)

        try await run("INSERT INTO items VALUES (3501, 0)")
        await query.goToLastPage()
        XCTAssertEqual(query.results.first?.exactTotal, 3_501)
    }

    /// The quick search is a filter too.
    func testTheQuickSearchDropsTheOldTotal() async {
        await controller.goToLastPage()
        await controller.applyQuickSearch("34")
        // Few enough to fit one page, whose rows are then the total.
        XCTAssertEqual(controller.exactTotal, 174)
        XCTAssertFalse(controller.statusText.contains("3500"), controller.statusText)
    }
}
