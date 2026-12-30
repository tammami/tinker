import DBCore
import DBSQL
import Foundation
import os

/// Signposts for the grid's data path, so Instruments and `XCTOSSignpostMetric` can
/// measure a page load from request to rows in the buffer (SPEC §12.6).
enum GridSignposts {
    static let signposter = OSSignposter(subsystem: "com.thinkfree.Tinker", category: "grid")
}

/// What a grid is showing.
public enum GridSource: Sendable, Hashable {
    /// A table or view, paged and sortable server-side, editable when it has a row identity.
    case table(TableRef)
    /// The result of a statement, streamed and read-only.
    case query(String)
}

/// A table's page came back with columns other than the ones the grid was built with:
/// the table was altered on the server since its columns were read.
public struct GridColumnsChangedError: Error, Sendable, CustomStringConvertible {
    public init() {}

    public var description: String {
        "The table's columns changed on the server since it was opened. Refresh to read them again."
    }
}

/// A page the grid asked for.
public struct PageRequest: Sendable, Hashable {
    public let page: Int
    public let strategy: PagingStrategy
    /// Where a keyset page starts. The loader returns its rows in ascending key order
    /// whichever way the cursor reads.
    public let cursor: KeysetCursor?
    public let sort: [PagePlanner.SortTerm]
    public let filter: [FilterRule]

    public init(
        page: Int,
        strategy: PagingStrategy,
        cursor: KeysetCursor? = nil,
        sort: [PagePlanner.SortTerm] = [],
        filter: [FilterRule] = []
    ) {
        self.page = page
        self.strategy = strategy
        self.cursor = cursor
        self.sort = sort
        self.filter = filter
    }
}

/// Rows and their description, as returned for one page.
public struct LoadedPage: Sendable {
    public let columns: [ColumnMeta]
    public let rows: [[DBValue]]

    public init(columns: [ColumnMeta], rows: [[DBValue]]) {
        self.columns = columns
        self.rows = rows
    }
}

/// Fetches pages for a grid. Implemented by the app over a connection session, and by
/// tests over fixed data.
public protocol GridDataLoader: Sendable {
    func loadPage(_ request: PageRequest) async throws -> LoadedPage
    /// Exact row count for the current filter, when the user asks for one.
    func exactCount(filter: [FilterRule]) async throws -> Int64
}

/// The grid's data model: what is loaded, what is pending, and what to fetch next.
///
/// It is `@MainActor` because the table view reads it directly during drawing; every
/// fetch it starts hops off the main actor and comes back (SPEC §12.1).
@MainActor
public final class GridModel {
    public private(set) var columns: [ColumnMeta] = []
    public private(set) var buffer: RowBuffer
    /// Every change to the buffer is recorded for ⌘Z, whoever makes it: the grid's own
    /// methods and the controllers that reach in. Undo below "Discard all" was the one
    /// thing a spreadsheet has that the grid did not (SPEC §12.3).
    public var edits = EditBuffer() {
        didSet {
            guard !isRestoringEdits, oldValue != edits else { return }
            undoStack.append(oldValue)
            if undoStack.count > Self.undoDepth { undoStack.removeFirst(undoStack.count - Self.undoDepth) }
            redoStack.removeAll()
        }
    }

    // MARK: - Undo

    static let undoDepth = 200
    private var undoStack: [EditBuffer] = []
    private var redoStack: [EditBuffer] = []
    private var isRestoringEdits = false

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Puts the edits back the way they were before the last change.
    public func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(edits)
        restore(previous)
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(edits)
        restore(next)
    }

    private func restore(_ buffer: EditBuffer) {
        isRestoringEdits = true
        edits = buffer
        isRestoringEdits = false
    }

    /// Forgets the history: after a commit the written edits are not there to undo, and
    /// after a reload the row indices they name mean nothing.
    private func clearUndoHistory() {
        undoStack.removeAll()
        redoStack.removeAll()
    }

    /// Rows known to exist. Grows as pages arrive and is exact once ``isExhausted``.
    public private(set) var rowCount = 0
    /// Exact total when it has been counted, else nil.
    public private(set) var totalCount: Int64?
    /// True once a short page proved there is nothing more.
    public private(set) var isExhausted = false
    /// The planner's estimate, used to size the scrollbar before an exact count exists.
    public var estimatedTotal: Int64?
    public private(set) var lastError: (any Error)?

    // MARK: - Pages (SPEC §12.7)

    /// The server page this grid is showing. A table tab shows one page at a time rather
    /// than scrolling the whole table, so the model holds exactly that page and its rows
    /// are numbered from zero within it.
    public private(set) var pageOffset = 0
    /// True while the grid pages. Query results stream instead, and set this false.
    public var isPaged = false
    /// The page's own size, which is the ceiling on what one page shows.
    public var pageSize: Int { buffer.pageSize }
    /// True when the page came back full, so there is at least one more.
    public var hasNextPage: Bool { isPaged && !isExhausted }
    public var hasPreviousPage: Bool { isPaged && pageOffset > 0 }
    /// The one-based row numbers this page covers, for the status bar.
    public var pageRange: ClosedRange<Int>? {
        guard isPaged, rowCount > 0 else { return nil }
        let first = pageOffset * pageSize + 1
        return first ... (first + rowCount - 1)
    }

    /// The strategy the page on screen was read with, for the status bar.
    public private(set) var pageStrategy: PagingStrategy = .offset

    /// Where the page being shown starts, so it can be read again without `OFFSET`. Set by
    /// a move before its rows arrive, so a refresh after a failed read tries the same
    /// place; nil when only the page number says where it is.
    private var pageCursor: KeysetCursor?

    /// Moves to another page, re-reading from the server (SPEC §12.7).
    ///
    /// A deep page next to the one shown continues from its rows' keys. Any other deep
    /// page has nothing to continue from and is found with `OFFSET`.
    public func goToPage(_ page: Int) async {
        guard isPaged else { return }
        let target = max(0, page)
        if keysetColumn(forServerPage: target) != nil, !loadingPages.isEmpty {
            // Next pressed again before the page arrived: its last key is about to be
            // known, and going without it would cost a scan of every row before it.
            let generation = loadGeneration
            await withCheckedContinuation { loadWaiters.append($0) }
            // Something else moved the grid meanwhile; that is the newer wish.
            guard generation == loadGeneration else { return }
        }
        pageCursor = cursor(movingTo: target)
        pageOffset = target
        await reload()
    }

    /// Moves to the last page of `total` matching rows. A deep one is read from the end of
    /// the key's order, so the server does not walk every row before it.
    public func goToLastPage(total: Int64) async {
        guard isPaged, total > 0 else { return }
        let target = Int((total - 1) / Int64(pageSize))
        pageCursor = .end(rows: Int(total - Int64(target) * Int64(pageSize)))
        pageOffset = target
        await reload()
    }

    /// The key a server page can be read by, when its depth, the sort and the key allow it.
    private func keysetColumn(forServerPage page: Int) -> String? {
        let strategy = planner?.strategy(
            page: page, userSort: sort, identityColumns: identityColumns, identityKind: identityKind)
        guard case let .keyset(column) = strategy else { return nil }
        return column
    }

    private func cursor(movingTo target: Int) -> KeysetCursor? {
        guard let column = keysetColumn(forServerPage: target) else { return nil }
        switch target {
        case pageOffset:
            return pageCursor
        case pageOffset + 1:
            return keyValue(ofRow: rowCount - 1, column: column).map(KeysetCursor.after)
        case pageOffset - 1:
            if let first = keyValue(ofRow: 0, column: column) { return .before(first) }
            // Every row of the page was deleted; where it started is still known.
            if case let .from(first) = pageCursor { return .before(first) }
            return nil
        default:
            return nil
        }
    }

    private func keyValue(ofRow row: Int, column: String) -> DBValue? {
        guard row >= 0, let index = columns.firstIndex(where: { $0.name == column }),
            let values = buffer.row(at: row), index < values.count
        else { return nil }
        return values[index]
    }

    /// The number of rows the filter matches, where it is known: ``exactRowCount()`` asked,
    /// or a short last page showed where the rows end. It goes with the filter it was
    /// counted under, follows what this grid writes, and is dropped rather than kept once
    /// something shows it is out of date.
    public private(set) var matchingTotal: Int64?

    /// Lets go of the total, when rows may have come or gone in a way nothing here saw.
    public func forgetMatchingTotal() { matchingTotal = nil }

    /// Keeps the total true to statements that have just been written to this grid's table.
    ///
    /// Over a whole table a new row is one more and a deleted one is one less. Under a
    /// filter, or in a query's result, a row written may or may not match, so the total is
    /// no longer known.
    public func noteWritten(_ kinds: [GeneratedStatement.Kind]) {
        guard let total = matchingTotal, !kinds.isEmpty else { return }
        guard case .table = source, filter.isEmpty else {
            matchingTotal = nil
            return
        }
        let added = kinds.count { $0 == .insert }
        let removed = kinds.count { $0 == .delete }
        matchingTotal = max(0, total + Int64(added) - Int64(removed))
    }

    /// Checks the total against a page that has just arrived.
    private func updateMatchingTotal(isLastPage: Bool) {
        let before = Int64(pageOffset) * Int64(pageSize)
        let end = before + Int64(rowCount)
        if isLastPage, rowCount > 0 || pageOffset == 0 {
            matchingTotal = end
        } else if let total = matchingTotal, isLastPage ? total > before : total < end {
            // An empty page where rows were counted, or rows past the last one counted.
            matchingTotal = nil
        }
    }

    /// The number of rows the filter matches, which is what "last page" needs.
    /// Runs a `COUNT`, so it is only ever called when the user asks to go there.
    ///
    /// Nil when the count failed, and when the filter changed while the server was
    /// counting: that number answers a question no longer asked.
    public func exactRowCount() async -> Int64? {
        let counted = filter
        let total = try? await loader.exactCount(filter: counted)
        guard counted == filter else { return nil }
        matchingTotal = total
        return total
    }

    public let source: GridSource
    public let dialect: SQLDialect
    /// Columns that identify a row. Empty means the grid is read-only.
    public private(set) var identityColumns: [String] = []
    public private(set) var identityKind: DBValueKind?

    public var sort: [PagePlanner.SortTerm] = []
    public var filter: [FilterRule] = [] {
        didSet { if filter != oldValue { matchingTotal = nil } }
    }

    private let loader: any GridDataLoader
    private let planner: PagePlanner?
    private var loadingPages: Set<Int> = []

    public init(
        source: GridSource,
        dialect: SQLDialect,
        loader: any GridDataLoader,
        columns: [ColumnMeta] = [],
        identityColumns: [String] = [],
        identityKind: DBValueKind? = nil,
        buffer: RowBuffer = RowBuffer()
    ) {
        self.source = source
        self.dialect = dialect
        self.loader = loader
        self.columns = columns
        self.identityColumns = identityColumns
        self.identityKind = identityKind
        self.buffer = buffer
        planner =
            if case let .table(table) = source {
                PagePlanner(dialect: dialect, table: table)
            } else {
                nil
            }
    }

    /// How many rows the table view should claim, including the pending new rows.
    ///
    /// Before an exact count exists the estimate sizes the scrollbar, so dragging it to
    /// the end works on a table nobody has counted (SPEC §12.6).
    public var displayRowCount: Int {
        let known =
            if let total = totalCount {
                Int(total)
            } else if !isPaged, filter.isEmpty, let estimate = estimatedTotal,
                estimate > Int64(rowCount)
            {
                // The estimate counts the whole table. Under a filter it is not the number of
                // matching rows, and using it draws thousands of rows that hold nothing —
                // which is what a filtered grid looked like when its first page failed to load.
                Int(estimate)
            } else {
                rowCount
            }
        return known + edits.pendingInserts.count
    }

    /// True when `row` is one of the rows the user is adding rather than a loaded row.
    public func isPendingInsertRow(_ row: Int) -> Bool {
        let base = displayRowCount - edits.pendingInserts.count
        return row >= base && row < displayRowCount
    }

    /// The pending insert shown at `row`, if that row is one.
    public func pendingInsert(at row: Int) -> PendingInsert? {
        let base = displayRowCount - edits.pendingInserts.count
        let offset = row - base
        guard offset >= 0, offset < edits.pendingInserts.count else { return nil }
        return edits.pendingInserts[offset]
    }

    /// For a query result: the one table its rows come from, once that is known, so
    /// the rows can be edited the way a table tab's are.
    public var editTarget: TableRef?
    /// For a query result: the columns that are the table's own; an expression or an
    /// alias has nothing to write back to. nil means every column.
    public var editableColumns: Set<String>?
    /// For a query result: every column of that table that takes a value, whether the
    /// query selected it or not. A deleted row is put back only when all of them were
    /// loaded; nil means the grid shows the whole table, as a table tab does.
    public var tableColumns: Set<String>?
    /// The table's auto-increment (serial, identity) columns, when known, so a new row's
    /// key is read from the number MySQL reports only when that number is the key.
    public var autoIncrementColumns: Set<String>?

    /// The table a commit writes to: the table shown, or the one a query reads.
    public var writableTable: TableRef? {
        if case let .table(table) = source { return table }
        return editTarget
    }

    /// True when the grid may be edited: its rows belong to a table that has a row identity.
    public var isEditable: Bool {
        writableTable != nil && !identityColumns.isEmpty
    }

    /// Why editing is unavailable, for the status bar.
    public var readOnlyReason: String? {
        switch source {
        case .query:
            editTarget == nil
                ? "Read only — select from one table with its primary key to edit"
                : (identityColumns.isEmpty ? "Read only — the key is not in the result" : nil)
        case .table: identityColumns.isEmpty ? "No primary key — read only" : nil
        }
    }

    /// Changes which columns identify a row, once a query result reveals its columns.
    public func setIdentity(columns: [String], kind: DBValueKind?) {
        identityColumns = columns
        identityKind = kind
    }

    public func isColumnEditable(_ column: Int) -> Bool {
        guard isEditable, columns.indices.contains(column) else { return false }
        guard let editableColumns else { return true }
        return editableColumns.contains(columns[column].name)
    }

    /// The column typing starts in on a new row: the first one shown that the user would
    /// fill in. The server numbers an auto-increment column and refuses a generated one a
    /// value, so both are passed over while another column is there to type in. With none,
    /// it is the first column shown, so the row still opens somewhere.
    public func firstColumnToFill(hidden: Set<String> = []) -> Int {
        let shown = columns.indices.filter { !hidden.contains(columns[$0].name) }
        let toFill = shown.first { position in
            let name = columns[position].name
            return isColumnEditable(position)
                && autoIncrementColumns?.contains(name) != true
                && tableColumns?.contains(name) != false
        }
        return toFill ?? shown.first ?? 0
    }

    // MARK: - Reading

    /// The value to draw, reading the edit overlay first.
    public func value(row: Int, column: Int) -> DBValue? {
        guard column < columns.count else { return nil }
        if let insert = pendingInsert(at: row) {
            return insert.values[columns[column].name] ?? .null
        }
        guard let loaded = buffer.row(at: row), column < loaded.count else { return nil }
        guard edits.isEmpty == false, let identity = rowIdentity(row) else { return loaded[column] }
        return edits.value(identity: identity, column: columns[column].name, loaded: loaded[column])
    }

    /// The row as loaded, ignoring pending edits.
    public func loadedRow(_ row: Int) -> [DBValue]? { buffer.row(at: row) }

    public func changeState(row: Int, column: Int) -> CellChangeState {
        guard column < columns.count else { return .unchanged }
        if isPendingInsertRow(row) { return .inserted }
        guard !edits.isEmpty, let identity = rowIdentity(row) else { return .unchanged }
        return edits.state(identity: identity, column: columns[column].name)
    }

    public func rowChangeState(_ row: Int) -> CellChangeState {
        if isPendingInsertRow(row) { return .inserted }
        guard !edits.isEmpty, let identity = rowIdentity(row) else { return .unchanged }
        return edits.rowState(identity: identity)
    }

    /// The identity of the loaded row at `row`, the key its edits live under.
    /// What to hold on to for a row whose position may change; nil for one not loaded.
    public func reference(toRow row: Int) -> GridRowReference? {
        if let insert = pendingInsert(at: row) { return .new(insert.id) }
        return rowIdentity(row).map(GridRowReference.loaded)
    }

    /// Where a row is now; nil when it is not among the rows held, on another page say.
    public func row(for reference: GridRowReference) -> Int? {
        switch reference {
        case let .loaded(identity):
            return (0 ..< rowCount).first { rowIdentity($0) == identity }
        case let .new(id):
            guard let offset = edits.pendingInserts.firstIndex(where: { $0.id == id }) else { return nil }
            return displayRowCount - edits.pendingInserts.count + offset
        }
    }

    public func rowIdentity(_ row: Int) -> RowIdentity? {
        identity(ofRow: row).map(RowIdentity.init)
    }

    /// The identity values of a loaded row, as loaded.
    public func identity(ofRow row: Int) -> [String: DBValue]? {
        guard let loaded = buffer.row(at: row) else { return nil }
        var identity: [String: DBValue] = [:]
        for name in identityColumns {
            guard let index = columns.firstIndex(where: { $0.name == name }), index < loaded.count else {
                return nil
            }
            identity[name] = loaded[index]
        }
        return identity.isEmpty ? nil : identity
    }

    // MARK: - Loading

    /// The order pages are actually fetched in.
    ///
    /// Without an `ORDER BY`, `LIMIT`/`OFFSET` reads rows in whatever order the server
    /// finds them, so paging would repeat and skip rows. When the user has not chosen a
    /// sort, the row identity supplies a stable one.
    public var effectiveSort: [PagePlanner.SortTerm] {
        if !sort.isEmpty { return sort }
        return identityColumns.map { PagePlanner.SortTerm(column: $0, ascending: true) }
    }

    /// The strategy for a page of a grid that scrolls. A paged grid's is ``pageStrategy``.
    ///
    /// A keyset cursor can only continue from a row already in hand, so it is used when
    /// the planner allows it *and* the preceding page is loaded. Dragging the scrollbar
    /// into unloaded territory falls back to `OFFSET`, which can position anywhere.
    public func strategy(forPage page: Int) -> PagingStrategy {
        let preferred =
            planner?.strategy(
                page: page, userSort: sort,
                identityColumns: identityColumns, identityKind: identityKind
            ) ?? .offset
        guard case let .keyset(column) = preferred else { return .offset }
        return keysetAnchor(forPage: page, column: column) == nil ? .offset : preferred
    }

    /// The key value of the last row before `page`, which is where a keyset page resumes.
    func keysetAnchor(forPage page: Int, column: String) -> DBValue? {
        guard page > 0 else { return nil }
        return keyValue(ofRow: page * buffer.pageSize - 1, column: column)
    }

    /// Loads whatever `range` needs and returns once it is resident.
    ///
    /// Pages already in flight are not requested twice, so scrolling quickly through a
    /// large table does not pile up duplicate queries.
    public func ensureLoaded(range: Range<Int>) async {
        guard !range.isEmpty else { return }
        buffer.noteViewport(page: buffer.page(containing: range.lowerBound))
        let missing = buffer.missingPages(for: range).filter { !loadingPages.contains($0) }
        guard !missing.isEmpty else { return }
        for page in missing {
            await load(page: page)
        }
    }

    /// Bumped by every reload. A page load that started under an earlier generation
    /// describes a sort, filter or page the grid has since moved away from, and its rows
    /// are dropped when they arrive rather than stored over the newer ones.
    private var loadGeneration = 0

    /// Page moves waiting for the load in flight to end, whichever way it ends.
    private var loadWaiters: [CheckedContinuation<Void, Never>] = []

    /// Loads one page, ignoring a request for a page already in flight.
    public func load(page: Int) async {
        await load(page: page, replacingRows: false)
    }

    /// With `replacingRows`, what is held goes the moment the answer is in, whatever the
    /// answer is: new rows take its place, and a failure leaves nothing unvouched for.
    private func load(page: Int, replacingRows: Bool) async {
        guard !loadingPages.contains(page) else { return }
        loadingPages.insert(page)
        let generation = loadGeneration
        defer {
            // A reload cleared the set already; the page there belongs to the new load.
            if generation == loadGeneration { loadingPages.remove(page) }
            let waiting = loadWaiters
            loadWaiters.removeAll()
            for waiter in waiting { waiter.resume() }
        }

        var request = pageRequest(page: page)
        let signpost = GridSignposts.signposter.beginInterval(
            "page load", id: GridSignposts.signposter.makeSignpostID())
        defer { GridSignposts.signposter.endInterval("page load", signpost) }
        do {
            var loaded = try await loader.loadPage(request)
            if case .before = request.cursor, loaded.rows.count < buffer.pageSize,
                generation == loadGeneration
            {
                // Too few rows are left before the cursor for this to be a deep page: many
                // were deleted since. Only counting from the start says what is on it now.
                pageCursor = nil
                request = pageRequest(page: page)
                loaded = try await loader.loadPage(request)
            }
            // Two header clicks in a row start two loads; whichever answers last used to
            // win, so the rows could be sorted by one column while the header pointed at
            // another. Only the load of the current generation may store anything.
            guard generation == loadGeneration else { return }
            if replacingRows { forgetLoadedRows() }
            // A table's page is `SELECT *`, but its columns were read when the tab opened.
            // After someone else adds, drops or reorders one, each value would be drawn —
            // and edited, and used as an original value in a WHERE — under its neighbour's
            // name. Such a page is refused until the columns are read again.
            if case .table = source, !columns.isEmpty, !loaded.columns.isEmpty,
                loaded.columns.map(\.name) != columns.map(\.name)
            {
                lastError = GridColumnsChangedError()
                return
            }
            if columns.isEmpty { columns = loaded.columns }
            buffer.store(page: page, rows: loaded.rows)
            let end = page * buffer.pageSize + loaded.rows.count
            rowCount = max(rowCount, end)
            if isPaged {
                pageStrategy = request.strategy
                if let column = keysetColumn(forServerPage: pageOffset),
                    let first = keyValue(ofRow: 0, column: column)
                {
                    pageCursor = .from(first)
                }
            }
            var isLastPage = loaded.rows.count < buffer.pageSize
            if case .end = request.cursor { isLastPage = true }
            if isLastPage {
                isExhausted = true
                totalCount = Int64(rowCount)
            }
            if isPaged { updateMatchingTotal(isLastPage: isLastPage) }
            lastError = nil
        } catch {
            guard generation == loadGeneration else { return }
            if replacingRows { forgetLoadedRows() }
            lastError = error
        }
    }

    /// What to ask the loader for. In paged mode the model holds one page, so its own page
    /// 0 is whichever server page the pager is on.
    private func pageRequest(page: Int) -> PageRequest {
        var strategy = PagingStrategy.offset
        var cursor: KeysetCursor?
        if isPaged {
            if let pageCursor, let column = keysetColumn(forServerPage: pageOffset) {
                strategy = .keyset(column: column)
                cursor = pageCursor
            }
        } else {
            strategy = self.strategy(forPage: page)
            if case let .keyset(column) = strategy {
                cursor = keysetAnchor(forPage: page, column: column).map(KeysetCursor.after)
            }
        }
        return PageRequest(
            page: pageOffset + page, strategy: strategy, cursor: cursor, sort: effectiveSort, filter: filter)
    }

    /// Appends streamed rows, for a query result rather than a paged table.
    public func appendStreamed(columns newColumns: [ColumnMeta], batch: RowBatch) {
        if columns.isEmpty { columns = newColumns }
        buffer.append(batch.rows, startingAt: batch.startIndex)
        rowCount = max(rowCount, batch.startIndex + batch.rows.count)
    }

    public func markStreamComplete() {
        isExhausted = true
        totalCount = Int64(rowCount)
    }

    /// True when the stream has produced as many rows as the buffer will hold, which is
    /// where the app offers "Load more", "Export to file" or "Cancel" (SPEC §12.1).
    public var hasReachedMemoryCap: Bool {
        rowCount >= buffer.rowCapacity
    }

    /// How much "Load more" adds each time (SPEC §12.1: "Load more (200k)").
    public static let memoryCapStep = 200_000

    /// Lets the stream go on past the cap by another `rows`, at the user's request.
    public func raiseMemoryCap(by rows: Int = GridModel.memoryCapStep) {
        buffer.rowCapacity += max(0, rows)
    }

    /// Counts rows for the current filter.
    public func loadExactCount() async {
        do {
            totalCount = try await loader.exactCount(filter: filter)
        } catch {
            lastError = error
        }
    }

    /// Throws away every loaded row and re-reads the page. Pending edits stay: they are
    /// keyed by row identity, not position (ADR-0047), so an edit to the row with id 42
    /// is still that row's edit after a sort, a filter, another page or a refresh, and
    /// is drawn again wherever the row turns up. `keepingNewRows` is kept for callers
    /// and no longer changes anything: new rows have no position to lose either.
    public func reload(keepingNewRows: Bool = true) async {
        _ = keepingNewRows
        loadGeneration += 1
        forgetLoadedRows()
        loadingPages.removeAll()
        await load(page: 0)
    }

    /// Re-reads the rows on screen, which stay until the new ones arrive.
    ///
    /// For a write, where the user is still working where they were. `reload` empties the
    /// grid first, which suits rows that are about to be different ones. Here a table view
    /// that looked during the read found no rows, lost its scroll position and came back
    /// at the top.
    public func rereadRows() async {
        loadGeneration += 1
        loadingPages.removeAll()
        await load(page: 0, replacingRows: true)
    }

    private func forgetLoadedRows() {
        buffer.removeAll()
        rowCount = 0
        totalCount = nil
        isExhausted = false
    }

    /// Applies a new sort and reloads from the first page, as server-side sorting requires.
    public func setSort(_ terms: [PagePlanner.SortTerm]) async {
        sort = terms
        pageOffset = 0
        pageCursor = nil
        await reload()
    }

    public func setFilter(_ rules: [FilterRule]) async {
        filter = rules
        pageOffset = 0
        pageCursor = nil
        await reload()
    }

    /// Cycles one column's sort: none → ascending → descending → none.
    public func cycleSort(column: String, additive: Bool) async {
        var terms = additive ? sort : sort.filter { $0.column == column }
        if let index = terms.firstIndex(where: { $0.column == column }) {
            if terms[index].ascending {
                terms[index] = PagePlanner.SortTerm(column: column, ascending: false)
            } else {
                terms.remove(at: index)
            }
        } else {
            terms.append(PagePlanner.SortTerm(column: column, ascending: true))
        }
        await setSort(terms)
    }

    // MARK: - Editing

    /// Records a cell edit, if the grid is editable.
    @discardableResult
    public func setValue(_ value: DBValue, row: Int, column: Int) -> Bool {
        guard isColumnEditable(column) else { return false }
        if let insert = pendingInsert(at: row) {
            edits.setInsertValue(value, id: insert.id, column: columns[column].name)
            return true
        }
        guard
            let loaded = buffer.row(at: row), column < loaded.count,
            let identity = rowIdentity(row)
        else { return false }
        edits.setValue(value, identity: identity, column: columns[column].name, loaded: loaded[column])
        return true
    }

    @discardableResult
    public func markDeleted(rows: [Int]) -> Bool {
        guard isEditable else { return false }
        for row in rows {
            if let insert = pendingInsert(at: row) {
                edits.removeInsert(id: insert.id)
                continue
            }
            guard let identity = rowIdentity(row) else { continue }
            edits.markDeleted(identity: identity)
        }
        return true
    }

    /// Adds an empty row at the end for the user to fill in.
    @discardableResult
    public func addRow() -> PendingInsert? {
        guard isEditable else { return nil }
        return edits.addInsert()
    }

    /// The statements a commit of `scope` would run, for the preview sheet.
    public func pendingStatements(_ scope: CommitScope = .everything) throws -> [GeneratedStatement] {
        guard let table = writableTable else { return [] }
        let generator = DMLGenerator(dialect: dialect, table: table, identityColumns: identityColumns)
        return try edits.statements(using: generator, scope: scope)
    }

    /// Runs the pending statements of `scope` and, on success, clears them from the
    /// buffer. On any failure nothing is written and the edits stay put.
    @discardableResult
    public func commit(
        using runner: any GridStatementRunner, scope: CommitScope = .everything
    ) async throws -> CommitResult {
        try await commitRecordingRevert(using: runner, scope: scope).result
    }

    /// What a commit did, and what would put it back.
    public struct CommitOutcome: Sendable {
        public let result: CommitResult
        /// The statements that would restore what this commit replaced, or a plan that
        /// says why it cannot be restored (ADR-0060).
        public let revert: RevertPlan
        /// What was written, in the order it ran, so a tab can say "1 row updated"
        /// rather than "1 statement".
        public let written: [GeneratedStatement.Kind]
    }

    /// Runs the pending statements of `scope` and, on success, clears them from the
    /// buffer — and works out, before running a thing, what would put them back.
    public func commitRecordingRevert(
        using runner: any GridStatementRunner, scope: CommitScope = .everything
    ) async throws -> CommitOutcome {
        guard let table = writableTable else {
            return CommitOutcome(
                result: try await GridCommitter().commit([], using: runner), revert: .nothing, written: [])
        }
        let generator = DMLGenerator(dialect: dialect, table: table, identityColumns: identityColumns)
        // Only what is written now is cleared afterwards: an edit that arrives while the
        // statements are on the server stays pending for the next commit.
        let snapshot = edits.snapshot(scope)
        let statements = try edits.statements(using: generator, snapshot: snapshot)
        // Built here, while the rows still hold the values the write is about to replace:
        // the page is re-read afterwards and by then the old values are gone.
        let planner = RevertPlanner(
            generator: generator, identityColumns: identityColumns, columns: columns,
            autoIncrementColumns: autoIncrementColumns)
        let undoing = revertOfLoadedRows(snapshot, planner: planner)
        let result = try await GridCommitter().commit(statements, using: runner)
        let revert = revertAddingInserts(undoing, snapshot: snapshot, result: result, planner: planner)
        edits.remove(committed: snapshot)
        noteWritten(statements.map(\.kind))
        // What was written is on the server; undoing it here would show the grid a state
        // the server no longer has. `revert` is how it is taken back instead.
        clearUndoHistory()
        return CommitOutcome(result: result, revert: revert, written: statements.map(\.kind))
    }

    /// The inverses that are known before the write runs: the edits' old values and the
    /// deleted rows, both read from what the grid loaded.
    private func revertOfLoadedRows(_ snapshot: EditBuffer.Snapshot, planner: RevertPlanner) -> RevertPlan {
        var statements: [GeneratedStatement] = []
        var blocked: [String] = []
        let loaded = loadedRowsByIdentity(snapshot)
        for identity in snapshot.deletions.sorted(by: { $0.sortKey < $1.sortKey }) {
            do {
                statements.append(
                    try planner.inverseOfDelete(loadedRow: loaded[identity] ?? [:], tableColumns: tableColumns))
            } catch {
                blocked.append(Self.reason(error))
            }
        }
        for identity in snapshot.edits.keys.sorted(by: { $0.sortKey < $1.sortKey }) {
            guard let edit = snapshot.edits[identity], !edit.changes.isEmpty else { continue }
            do {
                statements.append(
                    try planner.inverseOfUpdate(
                        changes: edit.changes,
                        loaded: loaded[identity] ?? [:],
                        originalIdentity: edit.originalIdentity))
            } catch {
                blocked.append(Self.reason(error))
            }
        }
        return RevertPlan(statements: statements, blocked: blocked)
    }

    /// The inverses that are only known afterwards: a new row can only be deleted once the
    /// server has said which key it got.
    private func revertAddingInserts(
        _ plan: RevertPlan, snapshot: EditBuffer.Snapshot, result: CommitResult, planner: RevertPlanner
    ) -> RevertPlan {
        guard !snapshot.insertions.isEmpty else { return plan }
        var statements: [GeneratedStatement] = []
        var blocked = plan.blocked
        for (index, insert) in snapshot.insertions.enumerated() {
            let identity = RevertPlanner.insertedIdentity(
                identityColumns: identityColumns,
                supplied: insert.values,
                returnedRow: index < result.insertedRows.count ? result.insertedRows[index] : nil,
                returnedColumns: result.insertedColumns,
                lastInsertID: index < result.insertLastIDs.count ? result.insertLastIDs[index] : nil,
                autoIncrementColumns: planner.autoIncrementColumns)
            guard let identity else {
                blocked.append("the server did not report the new row's key")
                continue
            }
            do {
                statements.append(try planner.inverseOfInsert(identity: identity))
            } catch {
                blocked.append(Self.reason(error))
            }
        }
        // A new row's delete runs first, as a commit runs its deletes before its inserts.
        return RevertPlan(statements: statements + plan.statements, blocked: blocked)
    }

    /// Every loaded row the snapshot touches, keyed by identity and by column name.
    private func loadedRowsByIdentity(_ snapshot: EditBuffer.Snapshot) -> [RowIdentity: [String: DBValue]] {
        let wanted = Set(snapshot.edits.keys).union(snapshot.deletions)
        guard !wanted.isEmpty else { return [:] }
        var rows: [RowIdentity: [String: DBValue]] = [:]
        for row in 0 ..< rowCount {
            guard let identity = rowIdentity(row), wanted.contains(identity), rows[identity] == nil,
                let values = loadedRow(row)
            else { continue }
            var byName: [String: DBValue] = [:]
            for (index, column) in columns.enumerated() where index < values.count {
                byName[column.name] = values[index]
            }
            rows[identity] = byName
            if rows.count == wanted.count { break }
        }
        return rows
    }

    private static func reason(_ error: any Error) -> String {
        (error as? RevertError)?.description ?? String(describing: error)
    }
}
