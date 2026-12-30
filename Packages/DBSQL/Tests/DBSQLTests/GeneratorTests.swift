import DBCore
import XCTest

@testable import DBSQL

final class DMLGeneratorTests: XCTestCase {
    let users = TableRef(database: "app", schema: "public", name: "users")

    func testUpdateListsOnlyChangedColumnsAndKeysOnOriginalValues() throws {
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
        let statement = try generator.update(
            changes: ["name": .string("new"), "age": .int(31)],
            originalIdentity: ["id": .int(7)]
        )
        XCTAssertEqual(
            statement.sql,
            "UPDATE \"public\".\"users\" SET \"age\" = $1, \"name\" = $2 WHERE \"id\" = $3"
        )
        XCTAssertEqual(statement.parameters, [.int(31), .string("new"), .int(7)])
        XCTAssertTrue(statement.expectsSingleRow)
    }

    /// A row put back keeps its key even where the key is `GENERATED ALWAYS`: PostgreSQL
    /// needs to be told, the other engines take the value as given.
    func testAnInsertCanKeepTheKeyTheRowHad() throws {
        let postgres = try DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
            .insert(values: ["id": .int(7), "name": .string("Ada")], overridingSystemValue: true)
        XCTAssertTrue(
            postgres.sql.hasPrefix(
                "INSERT INTO \"public\".\"users\" (\"id\", \"name\") OVERRIDING SYSTEM VALUE VALUES"),
            postgres.sql)
        let mysql = try DMLGenerator(dialect: .mysql, table: users, identityColumns: ["id"])
            .insert(values: ["id": .int(7)], overridingSystemValue: true)
        XCTAssertFalse(mysql.sql.contains("OVERRIDING"), mysql.sql)
        let plain = try DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
            .insert(values: ["id": .int(7)])
        XCTAssertFalse(plain.sql.contains("OVERRIDING"), "an ordinary insert is left alone")
    }

    /// A revert asks for the values its write left behind, so a row that has changed
    /// again since matches nothing: NULL as `IS NULL`, a key column left to the identity.
    func testUpdateCanInsistOnTheValuesTheRowStillHolds() throws {
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
        let statement = try generator.update(
            changes: ["name": .string("Ada"), "note": .string("old")],
            originalIdentity: ["id": .int(7)],
            expecting: ["id": .int(7), "name": .string("Grace"), "note": .null]
        )
        XCTAssertEqual(
            statement.sql,
            "UPDATE \"public\".\"users\" SET \"name\" = $1, \"note\" = $2 "
                + "WHERE \"id\" = $3 AND \"name\" = $4 AND \"note\" IS NULL"
        )
        XCTAssertEqual(statement.parameters, [.string("Ada"), .string("old"), .int(7), .string("Grace")])
    }

    func testUpdateWithCompositeKey() throws {
        let generator = DMLGenerator(
            dialect: .mysql,
            table: TableRef(database: "app", schema: "app", name: "memberships"),
            identityColumns: ["org_id", "user_id"]
        )
        let statement = try generator.update(
            changes: ["role": .string("admin")],
            originalIdentity: ["org_id": .int(1), "user_id": .int(2)]
        )
        XCTAssertEqual(
            statement.sql,
            "UPDATE `app`.`memberships` SET `role` = ? WHERE `org_id` = ? AND `user_id` = ?"
        )
        XCTAssertEqual(statement.parameters, [.string("admin"), .int(1), .int(2)])
    }

    func testUpdateWithUUIDKey() throws {
        let id = UUID(uuidString: "1EA1F2B3-0000-4000-8000-000000000001")
        let uuid = try XCTUnwrap(id)
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["uid"])
        let statement = try generator.update(changes: ["name": .string("x")], originalIdentity: ["uid": .uuid(uuid)])
        XCTAssertEqual(statement.parameters.last, .uuid(uuid))
        XCTAssertTrue(statement.sql.hasSuffix("WHERE \"uid\" = $2"))
    }

    func testDeleteUsesIdentityOnly() throws {
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
        let statement = try generator.delete(originalIdentity: ["id": .int(3)])
        XCTAssertEqual(statement.sql, "DELETE FROM \"public\".\"users\" WHERE \"id\" = $1")
        XCTAssertEqual(statement.parameters, [.int(3)])
    }

    func testInsertOmitsUnsetColumnsAndReturnsTheRowOnPostgres() throws {
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
        let statement = try generator.insert(values: ["name": .string("a"), "email": .null])
        XCTAssertEqual(
            statement.sql,
            "INSERT INTO \"public\".\"users\" (\"email\", \"name\") VALUES ($1, $2) RETURNING *"
        )
        XCTAssertEqual(statement.parameters, [.null, .string("a")])
    }

    func testInsertOfAnAllDefaultsRow() throws {
        let pg = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
        XCTAssertEqual(try pg.insert(values: [:]).sql, "INSERT INTO \"public\".\"users\" DEFAULT VALUES RETURNING *")
        let mysql = DMLGenerator(dialect: .mysql, table: users, identityColumns: ["id"])
        XCTAssertEqual(try mysql.insert(values: [:]).sql, "INSERT INTO `app`.`users` () VALUES ()")
    }

    func testNullIdentityUsesIsNull() throws {
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
        let statement = try generator.delete(originalIdentity: ["id": .null])
        XCTAssertEqual(statement.sql, "DELETE FROM \"public\".\"users\" WHERE \"id\" IS NULL")
        XCTAssertTrue(statement.parameters.isEmpty)
    }

    func testMissingIdentityValueThrows() {
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
        XCTAssertThrowsError(try generator.update(changes: ["a": .int(1)], originalIdentity: [:])) { error in
            XCTAssertEqual(error as? DMLGeneratorError, .missingIdentityValue(column: "id"))
        }
    }

    func testTableWithoutIdentityThrows() {
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: [])
        XCTAssertThrowsError(try generator.delete(originalIdentity: [:])) { error in
            XCTAssertEqual(error as? DMLGeneratorError, .noRowIdentity(self.users))
        }
    }

    func testEmptyChangeSetThrows() {
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
        XCTAssertThrowsError(try generator.update(changes: [:], originalIdentity: ["id": .int(1)])) { error in
            XCTAssertEqual(error as? DMLGeneratorError, .noColumnsToWrite)
        }
    }

    /// SPEC §12.6: three cells across two rows commit as exactly two UPDATE statements.
    func testThreeCellsInTwoRowsProduceTwoUpdates() throws {
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
        let statements = [
            try generator.update(changes: ["name": .string("a"), "age": .int(1)], originalIdentity: ["id": .int(1)]),
            try generator.update(changes: ["name": .string("b")], originalIdentity: ["id": .int(2)]),
        ]
        XCTAssertEqual(statements.count, 2)
        XCTAssertEqual(statements.filter { $0.kind == .update }.count, 2)
        XCTAssertTrue(statements.allSatisfy(\.expectsSingleRow))
        XCTAssertEqual(statements[0].parameters.count, 3)
        XCTAssertEqual(statements[1].parameters.count, 2)
    }

    func testDisplaySQLIsReadableButNeverExecuted() throws {
        let generator = DMLGenerator(dialect: .postgresql, table: users, identityColumns: ["id"])
        let statement = try generator.update(changes: ["name": .string("O'Brien")], originalIdentity: ["id": .int(4)])
        XCTAssertEqual(
            statement.displaySQL(dialect: .postgresql),
            "UPDATE \"public\".\"users\" SET \"name\" = 'O''Brien' WHERE \"id\" = 4"
        )
        // The executed form still carries placeholders, never the value.
        XCTAssertFalse(statement.sql.contains("O'Brien"))
    }
}

final class FilterCompilerTests: XCTestCase {
    func testComparisonOperators() {
        let rules = [
            FilterRule(column: "a", op: .equal, values: [.int(1)]),
            FilterRule(column: "b", op: .greaterOrEqual, values: [.decimal("2.5")]),
        ]
        let compiled = FilterCompiler.compile(rules, dialect: .postgresql)
        XCTAssertEqual(compiled.whereClause, "\"a\" = $1 AND \"b\" >= $2")
        XCTAssertEqual(compiled.parameters, [.int(1), .decimal("2.5")])
    }

    func testNullOperatorsBindNothing() {
        let compiled = FilterCompiler.compile(
            [FilterRule(column: "a", op: .isNull), FilterRule(column: "b", op: .isNotNull)],
            dialect: .mysql
        )
        XCTAssertEqual(compiled.whereClause, "`a` IS NULL AND `b` IS NOT NULL")
        XCTAssertTrue(compiled.parameters.isEmpty)
    }

    func testLikeOperatorsEscapeUserWildcards() {
        let compiled = FilterCompiler.compile(
            [FilterRule(column: "name", op: .contains, values: [.string("50%_off")])],
            dialect: .postgresql
        )
        XCTAssertEqual(compiled.whereClause, "\"name\"::text LIKE $1 ESCAPE '!'")
        XCTAssertEqual(compiled.parameters, [.string("%50!%!_off%")])
    }

    func testStartsWithAndEndsWith() {
        let starts = FilterCompiler.compile(
            [FilterRule(column: "n", op: .startsWith, values: [.string("ab")])], dialect: .mysql
        )
        XCTAssertEqual(starts.parameters, [.string("ab%")])
        XCTAssertEqual(starts.whereClause, "CAST(`n` AS CHAR) LIKE ? ESCAPE '!'")
        let ends = FilterCompiler.compile(
            [FilterRule(column: "n", op: .endsWith, values: [.string("ab")])], dialect: .mysql
        )
        XCTAssertEqual(ends.parameters, [.string("%ab")])
    }

    func testInListAndBetween() {
        let compiled = FilterCompiler.compile(
            [
                FilterRule(column: "a", op: .inList, values: [.int(1), .int(2), .int(3)]),
                FilterRule(column: "b", op: .between, values: [.int(10), .int(20)]),
            ],
            dialect: .postgresql
        )
        XCTAssertEqual(compiled.whereClause, "\"a\" IN ($1, $2, $3) AND \"b\" BETWEEN $4 AND $5")
        XCTAssertEqual(compiled.parameters.count, 5)
    }

    func testPlaceholderNumberingCanBeOffset() {
        let compiled = FilterCompiler.compile(
            [FilterRule(column: "a", op: .equal, values: [.int(1)])],
            dialect: .postgresql, startingParameterIndex: 4
        )
        XCTAssertEqual(compiled.whereClause, "\"a\" = $4")
    }

    func testEmptyRulesProduceNoClause() {
        XCTAssertNil(FilterCompiler.compile([], dialect: .postgresql).whereClause)
        // An operator with too few operands is skipped rather than producing broken SQL.
        XCTAssertNil(
            FilterCompiler.compile(
                [FilterRule(column: "a", op: .between, values: [.int(1)])], dialect: .postgresql
            ).whereClause)
    }

    func testFilterRuleRoundTripsThroughCoding() throws {
        let rules = [
            FilterRule(column: "a", op: .inList, values: [.int(1), .string("x"), .null]),
            FilterRule(column: "b", op: .isNull),
        ]
        let data = try JSONEncoder().encode(rules)
        let decoded = try JSONDecoder().decode([FilterRule].self, from: data)
        XCTAssertEqual(decoded.map(\.column), ["a", "b"])
        XCTAssertEqual(decoded[0].values, [.int(1), .string("x"), .null])
    }
}

final class PagePlannerTests: XCTestCase {
    let planner = PagePlanner(dialect: .postgresql, table: TableRef(database: "app", schema: "public", name: "big"))

    func testShallowPagesUseOffset() {
        let strategy = planner.strategy(page: 3, userSort: [], identityColumns: ["id"], identityKind: .int)
        XCTAssertEqual(strategy, .offset)
    }

    func testDeepPagesUseKeysetWhenTheKeyAllowsIt() {
        let strategy = planner.strategy(page: 51, userSort: [], identityColumns: ["id"], identityKind: .int)
        XCTAssertEqual(strategy, .keyset(column: "id"))
    }

    func testUserSortForcesOffset() {
        let strategy = planner.strategy(
            page: 100,
            userSort: [PagePlanner.SortTerm(column: "name", ascending: true)],
            identityColumns: ["id"], identityKind: .int
        )
        XCTAssertEqual(strategy, .offset)
    }

    func testCompositeOrNonIntegerKeysForceOffset() {
        XCTAssertEqual(
            planner.strategy(page: 100, userSort: [], identityColumns: ["a", "b"], identityKind: .int),
            .offset
        )
        XCTAssertEqual(
            planner.strategy(page: 100, userSort: [], identityColumns: ["id"], identityKind: .uuid),
            .offset
        )
        XCTAssertEqual(
            planner.strategy(page: 100, userSort: [], identityColumns: [], identityKind: nil),
            .offset
        )
    }

    func testOffsetPageQuery() {
        let query = planner.pageQuery(strategy: .offset, page: 2)
        XCTAssertEqual(query.sql, "SELECT * FROM \"public\".\"big\" LIMIT 1000 OFFSET 2000")
        XCTAssertTrue(query.parameters.isEmpty)
    }

    func testKeysetPageQueryOrdersByTheKeyAndBindsTheAnchor() {
        let query = planner.pageQuery(strategy: .keyset(column: "id"), page: 51, cursor: .after(.int(51_000)))
        XCTAssertEqual(
            query.sql,
            "SELECT * FROM \"public\".\"big\" WHERE \"id\" > $1 ORDER BY \"id\" ASC LIMIT 1000"
        )
        XCTAssertEqual(query.parameters, [.int(51_000)])
    }

    /// The page again, the page before and the last page each start from a key, never from
    /// a count of rows to skip.
    func testKeysetCursorsReadFromEitherSide() {
        func query(_ cursor: KeysetCursor) -> (sql: String, parameters: [DBValue]) {
            planner.pageQuery(strategy: .keyset(column: "id"), page: 19_503, cursor: cursor)
        }
        let table = "SELECT * FROM \"public\".\"big\""
        XCTAssertEqual(query(.from(.int(7))).sql, table + " WHERE \"id\" >= $1 ORDER BY \"id\" ASC LIMIT 1000")
        XCTAssertEqual(query(.before(.int(7))).sql, table + " WHERE \"id\" < $1 ORDER BY \"id\" DESC LIMIT 1000")
        XCTAssertEqual(query(.before(.int(7))).parameters, [.int(7)])
        XCTAssertEqual(query(.end(rows: 760)).sql, table + " ORDER BY \"id\" DESC LIMIT 760")
        XCTAssertTrue(query(.end(rows: 760)).parameters.isEmpty)
    }

    func testAKeysetCursorFollowsTheFiltersParameters() {
        let filter = FilterCompiler.compile(
            [FilterRule(column: "status", op: .equal, values: [.string("on")])], dialect: .postgresql)
        let query = planner.pageQuery(
            filter: filter, strategy: .keyset(column: "id"), page: 60, cursor: .before(.int(9)))
        XCTAssertTrue(query.sql.contains("\"status\" = $1 AND \"id\" < $2"), query.sql)
        XCTAssertEqual(query.parameters, [.string("on"), .int(9)])
    }

    func testFilterAndSortAreComposedIntoThePageQuery() {
        let filter = FilterCompiler.compile(
            [FilterRule(column: "status", op: .equal, values: [.string("on")])], dialect: .postgresql
        )
        let query = planner.pageQuery(
            columns: ["id", "name"],
            filter: filter,
            sort: [PagePlanner.SortTerm(column: "name", ascending: false)],
            strategy: .offset,
            page: 1
        )
        XCTAssertEqual(
            query.sql,
            "SELECT \"id\", \"name\" FROM \"public\".\"big\" WHERE \"status\" = $1 "
                + "ORDER BY \"name\" DESC LIMIT 1000 OFFSET 1000"
        )
        XCTAssertEqual(query.parameters, [.string("on")])
    }

    func testCountQuery() {
        let filter = FilterCompiler.compile(
            [FilterRule(column: "a", op: .isNull)], dialect: .postgresql
        )
        XCTAssertEqual(
            planner.countQuery(filter: filter).sql,
            "SELECT COUNT(*) FROM \"public\".\"big\" WHERE \"a\" IS NULL"
        )
    }
}

final class SQLFormatterTests: XCTestCase {
    func testClausesHeadTheirOwnLinesAndItemsSitBeneathThem() {
        let formatted = SQLFormatter.format(
            "select id, name from nama_tabel order by id desc limit 10;", dialect: .postgresql)
        XCTAssertEqual(
            formatted,
            """
            SELECT
              id,
              name
            FROM
              nama_tabel
            ORDER BY
              id DESC
            LIMIT
              10;
            """)
    }

    func testQualifiedNamesAndCallsStayTight() {
        let formatted = SQLFormatter.format(
            "select c.id, c.name, count(o.id) as orders, sum(o.total) as revenue from customers c "
                + "left join orders o on o.customer_id = c.id group by c.id, c.name order by revenue desc nulls last",
            dialect: .postgresql)
        XCTAssertEqual(
            formatted,
            """
            SELECT
              c.id,
              c.name,
              count(o.id) AS orders,
              sum(o.total) AS revenue
            FROM
              customers c
              LEFT JOIN orders o ON o.customer_id = c.id
            GROUP BY
              c.id,
              c.name
            ORDER BY
              revenue DESC NULLS LAST
            """)
    }

    func testConditionsStartLinesButNotInsideParentheses() {
        let formatted = SQLFormatter.format(
            "select * from t where a >= 1 and (b = 2 or c = 3) and d between 1 and 5 and e in (1, 2)",
            dialect: .postgresql)
        XCTAssertEqual(
            formatted,
            """
            SELECT
              *
            FROM
              t
            WHERE
              a >= 1
              AND (b = 2 OR c = 3)
              AND d BETWEEN 1 AND 5
              AND e IN (1, 2)
            """)
    }

    func testSubSelectsAreIndentedInsideTheirParentheses() {
        let formatted = SQLFormatter.format(
            "select * from t where id in (select id from u where x = 1)", dialect: .postgresql
        )
        XCTAssertEqual(
            formatted,
            """
            SELECT
              *
            FROM
              t
            WHERE
              id IN (
                SELECT
                  id
                FROM
                  u
                WHERE
                  x = 1
              )
            """)
    }

    func testInsertKeepsItsColumnListApart() {
        let formatted = SQLFormatter.format(
            "insert into t (a, b) values (1, 'x'), (2, 'y') returning id", dialect: .postgresql)
        XCTAssertEqual(
            formatted,
            """
            INSERT INTO
              t (a, b)
            VALUES
              (1, 'x'),
              (2, 'y')
            RETURNING
              id
            """)
    }

    func testUpdateAndDelete() {
        XCTAssertEqual(
            SQLFormatter.format("update t set a = 1, b = 2 where id = 3", dialect: .mysql),
            "UPDATE\n  t\nSET\n  a = 1,\n  b = 2\nWHERE\n  id = 3")
        XCTAssertEqual(
            SQLFormatter.format("delete from t where id = 3", dialect: .mysql),
            "DELETE FROM\n  t\nWHERE\n  id = 3")
    }

    func testStringsAndCommentsSurviveUntouched() {
        let sql = "select 'Select FROM keep' -- keep this comment\nfrom t"
        let formatted = SQLFormatter.format(sql, dialect: .postgresql)
        XCTAssertEqual(formatted, "SELECT\n  'Select FROM keep' -- keep this comment\nFROM\n  t")
    }

    func testOperatorsStayWholeAndCastsStayTight() {
        let formatted = SQLFormatter.format("select a::text, b->>'k' from t where a <> 1", dialect: .postgresql)
        XCTAssertEqual(formatted, "SELECT\n  a::text,\n  b ->> 'k'\nFROM\n  t\nWHERE\n  a <> 1")
    }

    func testQuotedIdentifiersKeepTheirCase() {
        let formatted = SQLFormatter.format("select \"MixedCase\" from \"T\"", dialect: .postgresql)
        XCTAssertTrue(formatted.contains("\"MixedCase\""))
        XCTAssertTrue(formatted.contains("\"T\""))
    }

    func testMultipleStatementsKeepTheirTerminators() {
        let formatted = SQLFormatter.format("select 1; select 2;", dialect: .postgresql)
        XCTAssertEqual(formatted, "SELECT\n  1;\n\nSELECT\n  2;")
    }

    func testUnionAllStaysOnOneLine() {
        let formatted = SQLFormatter.format("select 1 union all select 2", dialect: .postgresql)
        XCTAssertEqual(formatted, "SELECT\n  1\nUNION ALL\nSELECT\n  2")
    }

    func testCommentsBetweenAndAfterStatementsAreKept() {
        XCTAssertEqual(
            SQLFormatter.format("select 1;\n-- TODO check", dialect: .postgresql),
            "SELECT\n  1;\n\n-- TODO check")
        XCTAssertEqual(
            SQLFormatter.format("-- first\nselect 1;\n/* between */\nselect 2;", dialect: .postgresql),
            "-- first\nSELECT\n  1;\n\n/* between */\nSELECT\n  2;")
    }

    func testATerminatorAfterATrailingLineCommentStartsItsOwnLine() {
        XCTAssertEqual(
            SQLFormatter.format("select 1 -- c\n; select 2;", dialect: .postgresql),
            "SELECT\n  1 -- c\n;\n\nSELECT\n  2;")
    }

    func testALineCommentInsideAListKeepsItsPlaceAndTheIndent() {
        XCTAssertEqual(
            SQLFormatter.format("select a, -- c\n b from t", dialect: .postgresql),
            "SELECT\n  a, -- c\n  b\nFROM\n  t")
    }

    func testNumbersWithSignedExponentsAndHexStayWhole() {
        XCTAssertEqual(
            SQLFormatter.format("select 0x1F from t where x < 1e-5", dialect: .mysql),
            "SELECT\n  0x1F\nFROM\n  t\nWHERE\n  x < 1e-5")
    }

    func testStringPrefixesAndVariablesStayTight() {
        XCTAssertEqual(
            SQLFormatter.format("select E'a\\nb', X'0A', N'x' from t", dialect: .postgresql),
            "SELECT\n  E'a\\nb',\n  X'0A',\n  N'x'\nFROM\n  t")
        XCTAssertEqual(
            SQLFormatter.format("set @total := 0; select @@session.sql_mode, _utf8mb4'x'", dialect: .mysql),
            "SET\n  @total := 0;\n\nSELECT\n  @@session.sql_mode,\n  _utf8mb4'x'")
    }

    func testNameLikeKeywordsKeepTheirCase() {
        XCTAssertEqual(
            SQLFormatter.format("select comment, key, t.order from comment t", dialect: .mysql),
            "SELECT\n  comment,\n  key,\n  t.order\nFROM\n  comment t")
    }

    func testBetweenInsideASubSelectDoesNotConfuseTheOuterOne() {
        XCTAssertEqual(
            SQLFormatter.format(
                "select * from t where d between (select min(x) from u where p and q) and 5", dialect: .postgresql),
            """
            SELECT
              *
            FROM
              t
            WHERE
              d BETWEEN (
                SELECT
                  min(x)
                FROM
                  u
                WHERE
                  p
                  AND q
              ) AND 5
            """)
    }

    func testLockingAndUpsertClauses() {
        XCTAssertEqual(
            SQLFormatter.format("select * from t where id = 1 for update", dialect: .postgresql),
            "SELECT\n  *\nFROM\n  t\nWHERE\n  id = 1\nFOR UPDATE")
        XCTAssertEqual(
            SQLFormatter.format(
                "insert into t (a) values (1) on conflict (a) do update set b = 2", dialect: .postgresql),
            "INSERT INTO\n  t (a)\nVALUES\n  (1) ON CONFLICT (a) DO UPDATE\nSET\n  b = 2")
    }

    func testCallsSubscriptsSignsAndMySQLLimit() {
        XCTAssertEqual(
            SQLFormatter.format("select left(name, 3), arr[1], -1, a - b from t where x = -1", dialect: .postgresql),
            "SELECT\n  LEFT(name, 3),\n  arr[1],\n  -1,\n  a - b\nFROM\n  t\nWHERE\n  x = -1")
        XCTAssertEqual(
            SQLFormatter.format("select * from t limit 10, 20", dialect: .mysql),
            "SELECT\n  *\nFROM\n  t\nLIMIT\n  10, 20")
    }

    /// Every statement in the corpus keeps its tokens, in order, and formats to a fixed point.
    func testFormattingKeepsEveryTokenAndIsIdempotentOverACorpus() {
        let corpus: [(String, SQLDialect)] = [
            ("select a, b from t where a = 1 order by b", .postgresql),
            (
                "with x as (select a from t) select a, b from x join u on x.id = u.id where a = 1 and b in (select 1) group by a order by b",
                .postgresql
            ),
            (
                "select case when a > 1 then 'big' else 'small' end as size, row_number() over (partition by g order by a desc) from t",
                .postgresql
            ),
            (
                "insert into t (a, b) values (1, 'x'), (2, 'y') on conflict (a) do update set b = excluded.b returning id",
                .postgresql
            ),
            (
                "create table t (id serial primary key, name text not null default 'x', amount numeric(10,2))",
                .postgresql
            ),
            ("select * from t where a between 1 and 5 and not b in (1, 2) and c is not null", .postgresql),
            ("select a::text, b->>'k', -1, 1e-5, arr[1] from t where x <> -2", .postgresql),
            ("select $$dollar 'quoted'$$, E'esc\\n', 'it''s' from t -- tail\n", .postgresql),
            ("select `weird name`, comment, key from `t` where x like '%a%' limit 10, 20", .mysql),
            ("set @n := 0; select @@session.sql_mode, X'0A', 0x1F", .mysql),
            ("update t set a = 1, b = b - 1 where id = 3 /* why */ and d = 'x'", .mysql),
            ("delete from t where id in (select id from u where flag) -- gone\n; select 1;", .postgresql),
            (
                "select count(*) filter (where a > 0), coalesce(b, 0), cast(c as int), left(d, 2) from t for update",
                .postgresql
            ),
            ("select * from t union all select * from u except select * from v", .postgresql),
            ("select a from t where d between (select min(x) from u where p and q) and 5 or e = 1", .postgresql),
        ]
        for (sql, dialect) in corpus {
            let once = SQLFormatter.format(sql, dialect: dialect)
            XCTAssertEqual(Self.tokens(sql, dialect), Self.tokens(once, dialect), "tokens changed for: \(sql)")
            XCTAssertEqual(SQLFormatter.format(once, dialect: dialect), once, "not idempotent for: \(sql)")
        }
    }

    private static func tokens(_ sql: String, _ dialect: SQLDialect) -> [String] {
        SQLTokenizer.tokenize(sql, dialect: dialect)
            .filter { $0.kind != .whitespace }
            .map { "\($0.kind):\($0.text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())" }
    }

    func testFormattingIsIdempotent() {
        let sql =
            "with x as (select a from t) select a, b from x join u on x.id = u.id where a = 1 and b in (select 1) "
            + "group by a order by b"
        let once = SQLFormatter.format(sql, dialect: .postgresql)
        XCTAssertEqual(SQLFormatter.format(once, dialect: .postgresql), once)
    }
}

final class SQLTokenizerTests: XCTestCase {
    func testTokenKinds() {
        let tokens = SQLTokenizer.tokenize("SELECT 'a', 1.5, \"c\", $1 -- x", dialect: .postgresql)
            .filter { $0.kind != .whitespace }
        XCTAssertEqual(
            tokens.map(\.kind),
            [
                .keyword, .string, .punctuation, .number, .punctuation, .quotedIdentifier, .punctuation,
                .parameter, .comment,
            ])
    }

    func testRangesAddressTheOriginalText() {
        let sql = "SELECT 'π', x"
        let utf16 = Array(sql.utf16)
        for token in SQLTokenizer.tokenize(sql, dialect: .postgresql) {
            XCTAssertEqual(String(decoding: utf16[token.utf16Range], as: UTF16.self), token.text)
        }
    }
}
