# Changelog

All notable changes to Tinker are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[Semantic Versioning](https://semver.org/).

## [0.1.27] - 2026-12-31

### Fixed
- **Deep pages of a large table open faster, and so does saving on them.** On a table with a
  single integer key and no sort chosen, the last page, its neighbours and the re-read after
  a save no longer make the server walk every row before them. Going to the last page still
  counts the rows once.
- **The total follows the filter.** After going to the last page, a new filter kept showing the
  old total, and could leave Next off while there were more rows.
- **The total follows the rows.** The last page no longer reads "19503760 of 19503758" after
  rows arrive, and a row you add, delete or put back is counted at once. A total that can no
  longer be vouched for is left out.
- **A query tab's last page shows the right total** when reached with Next. It used to give
  the rows on that page as the total.

## [0.1.26] - 2026-11-05

### Changed
- **Add Row starts in the first column you would fill in.** An auto-increment key and a
  generated column are passed over, since the server fills those in.
- **Undo works on a production query tab**, and asks first. It used to be refused.

### Fixed
- **Commit no longer loses an edit.** With auto-commit off, an edit made right after another
  write could say "Committed" without reaching the server, and leave its row locked.
- **An edit on production is committed once.** In a query tab, Execute on the review sheet
  is now the whole commit, as it already was in a table tab. A statement you type that writes
  still waits for Commit.
- **Add Row takes you to the new row.** On a long table the grid now scrolls to the row and
  you can type straight away, with no scrolling and no click.
- **The grid stays where it is after a save.** Saving an edit used to send it back to the
  first row.
- **The inspector stays on the Row pane while you edit.** Moving to the next field used to
  switch it back to Cell and lose what you typed there.
- **What you type in the Row pane is kept when you click another row.** It used to be dropped
  without a word. It now goes to the row you typed it for.
- **A connection shows its real state after you edit it.** A connected row could show a hollow
  dot, look dimmed and have Disconnect turned off until the app was restarted.
- **No more stray rows in the sidebar.** A row could be left behind, showing a second state dot
  or printing its name across another row.

## [0.1.25] - 2026-11-02

### Added
- **MariaDB is its own choice in the connection editor**, with MariaDB's sea-lion logo in
  the sidebar from the start, before the connection has ever been opened. It uses the same
  driver as MySQL. If the server turns out to be the other one, the logo corrects itself
  the first time it connects.

### Changed
- **Open, Close and Refresh come first** when you right-click a database, and Open,
  Refresh, Reconnect and Disconnect come first when you right-click a connection.

### Fixed
- **The Events filter lists the scheduled events.** On the Objects tab, All showed the
  events but the Events filter said "Nothing here".
- **A selected table keeps its icon.** The blue table icon disappeared into the blue
  selection highlight; it now turns white like the name.
- **A finished export offers only Done.** Export stayed highlighted after a successful
  export, so pressing Return again wrote a second file. Change any setting to export again.

## [0.1.24] - 2026-10-30

### Fixed
- **Clearing the sidebar search shows every table again.** A Tables folder opened while
  the search was narrowing it kept showing only the tables that had matched, even after
  the search was cleared, while its badge still counted them all. Closing and reopening
  the connection was the only way back.

## [0.1.23] - 2026-10-29

### Added
- **⌘B shows and hides the sidebar**, as in most editors. ⌘⌥S still works.

### Fixed
- **Refresh shows what someone else changed in a table.** A column added by another
  person appeared only after the connection was closed and opened again. Refresh now
  reads the table's columns again, rebuilds the grid when they changed, and updates the
  Structure view and the sidebar too. If the table changed while you have unsaved edits,
  Tinker asks you to commit or discard them first rather than throwing them away.
- **Values are never shown under the wrong column.** After a column was added in the
  middle of a table or dropped by someone else, the grid could show each value under its
  neighbour's name. Such a page is now held back with a message asking for a Refresh.
- **The command palette (⌘K) works while you type.** Searching for a command showed the
  wrong row (typing “query builder” found nothing to pick), and the arrow keys did not
  move through the results.
- **MariaDB tables keep their defaults in the designer and Structure Sync.** A string
  default such as `'abc'` was quoted a second time and an expression default was treated
  as text. MySQL expression defaults are now written back correctly too, and a MySQL
  string default of `'NULL'` is no longer mistaken for no default.
- **MariaDB's own default collation can be chosen.** `utf8mb4_uca1400_ai_ci` and the
  other UCA 14 collations of MariaDB 10.10 and later were missing from the list.
- **Tables move from PostgreSQL to MariaDB.** A transfer stopped at the first
  `timestamptz` or JSON value. Timestamps now arrive as the same moment in the server's
  time zone; ones before 1970 or after 2038 arrive in UTC, and the transfer says so.
  Structure Sync no longer reports MariaDB's `int(11)` as a change.

## [0.1.22] - 2026-10-27

### Changed
- **Connection badges show each engine's own logo.** PostgreSQL, MySQL, Redis and SQLite
  connections now carry their project's logo on a white tile, so they read clearly in both
  light and dark appearance. MariaDB connections use the MySQL logo.

## [0.1.21] - 2026-10-21

### Fixed
- **Importing a SQL file into a MySQL database works on a connection without a default
  database.** Opening Import SQL File on a database in the sidebar and running a dump
  without a `USE` line stopped at the first `CREATE TABLE` with "No database selected".
  The file now runs in the database the import was opened on; a `USE` inside the file
  still takes precedence.

## [0.1.20] - 2026-09-30

### Fixed
- **A PostgreSQL statement no longer hangs after the server drops the connection.** When
  the server ended an idle session (an administrator's `pg_terminate_backend`,
  `idle_session_timeout`, a failover), the next statement on that connection waited for
  ever and the tab stayed busy. It now fails at once as a lost connection, so Tinker can
  reconnect.

## [0.1.19] - 2026-09-30

### Added
- **Every type each engine documents.** The type list in Structure now carries all of
  PostgreSQL's, MySQL's, MariaDB's and SQLite's types, grouped the way each manual groups
  them, with what the manual says of each: its size and its range.
  - A type is shown with its other names, `bigint · int8`, `character varying · varchar`,
    so a name known from another client is found at once.
  - The list follows the server: `vector` from MySQL 9.0, `uuid`, `inet4` and `inet6` on
    MariaDB, multirange types from PostgreSQL 14.
  - PostgreSQL columns can be arrays (`integer[]`), and the defaults offered are the
    engine's own: `gen_random_uuid()`, `now()`, `CURRENT_TIMESTAMP(6)`, `(UUID())`.
- **Foreign keys are chosen, not typed.** The table a key points at, its columns and the
  columns they point at come from lists of what the server has.
  - Choosing the table fills in its primary key and finds the column named after it
    (`customer_id` for `customers.id`).
  - Each ON DELETE and ON UPDATE action says what it does, and only the actions the engine
    carries out are offered. PostgreSQL and SQLite can defer the check to commit.
  - What the server would refuse is said before it is asked: types that differ, columns
    that are not unique where they are pointed at, SET NULL on a NOT NULL column.
- **Import Data.** “Import from CSV…” is now “Import Data…”, since it reads Excel and JSON
  too. The sheet shows the file, the sheet of the workbook and the table; each table
  column chooses the file column that fills it, with Match by Name and Match by Position.
  - Any sheet of a workbook can be imported, not only the first.
  - The encoding (UTF-8, UTF-16, Windows-1252, ISO-8859-1) and the separator are read from
    the file, and can be changed.
  - A number typed in Excel as `-8.59940239` arrives as that, not as the
    `-8.5994023899999995` Excel stores.
- **Redis: every data type.** Time series, Bloom and Cuckoo filters, Top-K, Count-min
  sketch, t-digest, vector sets, HyperLogLog, bitmaps and geospatial indexes each have
  their own view, under the name the Redis manual gives them. A key shows its encoding,
  its memory and how long it has been idle; hash fields show their own expiry, and New Key
  offers the types the server has.

### Changed
- **The Chart tab opens at once on a large result.** It draws at most 50 bars (or 20, or
  100), 8 slices, 1,000 points of a line or 2,000 of a scatter, and says what it drew:
  “Top 50 of 3,214 categories”. Lines keep their peaks and troughs. The chart is worked out
  off the main thread, and moving the pointer over it no longer redraws it.
- **One way to add a connection.** “New Redis Connection…” is gone from the New menu and
  the menu bar: New Connection… opens the same sheet, and Redis is chosen as its engine
  like PostgreSQL, MySQL and SQLite.

### Fixed
- Imported text no longer turns into odd characters when the file is a CSV saved by Excel
  in UTF-16 or Windows-1252, or separated by semicolons.
- An old `.xls` workbook, or any other binary file, is refused with a message asking for
  `.xlsx` instead of filling the columns with noise.
- Text holding a carriage return, a control character or something shaped like `_x0041_`
  comes back from an Excel export as it went in.
- A `true`/`false` cell of a workbook fills an integer column, and a generated column is
  no longer matched by name, which the server refused.
- PostgreSQL's `serial` types are offered for a new column only: an existing column cannot
  be altered to one.
- Redis: editing a hash field kept dropping the field's own expiry; a value page could
  land in another key opened meanwhile; creating a key with an expiry is now one
  transaction.
- A chart no longer takes `Infinity` in a `double precision` column for a value.

## [0.1.18] - 2026-09-29

### Added
- **Stop a running structure change.** While the review sheet executes, Cancel becomes
  Stop, which asks the server to end the statement (`KILL QUERY` on MySQL,
  `pg_cancel_backend` on PostgreSQL) instead of only closing the sheet. The failure is
  reported in the server's own words; PostgreSQL rolls the run back, and MySQL says which
  statements had already committed.
- **Live status while it runs.** The sheet shows the elapsed time, what the server says the
  statement is doing (“copy to tmp table”, “Waiting for table metadata lock”, “Waiting for
  lock (relation)”), and a percentage when the server estimates one: MariaDB's progress,
  MySQL's `performance_schema` stages, PostgreSQL index builds.
- **Map: all rows or just the selection.** A switch above the map moves between every row
  on the page and the rows that were selected when the map opened.

### Fixed
- The map showed nothing when the points were close together: the grouped markers had no
  look of their own. Groups now appear as numbered markers, and clicking one zooms to its
  points.

## [0.1.17] - 2026-09-29

### Fixed
- Opening Structure on a PostgreSQL table whose selected column is an integer no longer
  pushes the whole window up under the toolbar, hiding the tabs and the column headings.
  The Identity explanation added in 0.1.16 asked for more height than the window had.

## [0.1.16] - 2026-09-29

### Added
- **PostgreSQL identity columns, all three ways.** In Structure, an integer column's
  Identity is None, GENERATED BY DEFAULT or GENERATED ALWAYS, with what each means said
  beside the choice:
  - **BY DEFAULT:** the server numbers rows an insert leaves the column out of, and takes a
    value an insert gives.
  - **ALWAYS:** the server always numbers the rows. It refuses a given value unless the
    insert says OVERRIDING SYSTEM VALUE.

  Existing columns show which kind they are, and switching between the kinds changes the
  column in place, keeping its sequence. A serial column can be turned into an identity.
  Before, Tinker only knew "auto increment", always made it BY DEFAULT, and showed an
  ALWAYS column as if it were BY DEFAULT.

## [0.1.15] - 2026-09-29

### Added
- **Redis.** Add a Redis connection (New › New Redis Connection…, or pick Redis as the
  engine): host, port, an optional ACL user, password, TLS, SSH tunnel, read-only and
  production like any other connection. Double-click it to see db0…db15 with their key
  counts; double-click a database to open it.
  - **Keys:** search by pattern and type, and see each key's type, TTL and size. Edit
    strings (with Format JSON), hashes, lists, sets, sorted sets, streams (with their
    consumer groups) and JSON documents, a page at a time for big keys. You can also
    create, rename, duplicate, set or remove the expiry of, and delete keys. Deleting
    every key matching a pattern, and emptying a database, both ask for the name typed.
  - **Console:** commands as in `redis-cli`, printed the way `redis-cli` prints them,
    with history on ↑ and ↓. Commands that change the server are refused on a read-only
    connection and confirmed on a production one. Commands that would hijack or block
    the connection are refused with the reason.
  - **Server:** INFO by section, connected clients, the slow log and the configuration.
  - **Tools › Redis:** Transfer Keys, Data Synchronization and Structure Synchronization
    (search indexes and stream consumer groups), between Redis databases on the same
    server or on another one. They pair Redis only with Redis; the SQL tools never offer
    a Redis connection.
- **Import from Excel.** Import now reads `.xlsx` workbooks, including the ones Tinker
  exports. Columns map by their header, and dates come back as dates. Before, a
  workbook was read as CSV and its columns showed as binary noise.
- **New Database… and Drop Database…** on PostgreSQL, MySQL and MariaDB connections. A new
  database can be given an encoding, owner and template (PostgreSQL), or a character set
  and collation read from the server (MySQL). Dropping asks for the name typed and
  closes the database's tabs.

### Changed
- A connection shows its databases after it is opened with a double-click; a single click
  only selects it. ⌘T still opens a query on it directly.
- ⌘Q asks before quitting whenever tabs are open, not only when there is unsaved work.

### Fixed
- After dropping, truncating or pasting a table, the sidebar keeps every open branch open
  and filled; a database no longer shows open and empty until it is closed and reopened.
- Typing in the Snippets editor goes where the caret is.

## [0.1.14] - 2026-09-29

### Added
- **Latitude and longitude columns on the map.** A table that keeps its locations as two
  plain columns — `latitude`/`longitude`, `lat`/`lng`, `lattitude`/`long`, `lintang`/`bujur`,
  or with a prefix such as `pickup_lat`/`pickup_lng` — or as one `koordinat` column holding
  "lat, lng", now has a Map mode and a Map pane, whether the values are numbers or text.
  Values are read as they are typed: with spaces, with a decimal comma (`-8,5994`), or in
  degrees (`8°35'57"S`, `8,5 LS`). Rows with no location are skipped, and the map says how
  many values were unreadable or out of range. Columns named the wrong way round are read
  correctly and marked SWAPPED.
- **Show on Map from any cell of a row.** Right-click a row with a location to see it on a
  map over the grid, with its name and coordinates, and open it in Apple Maps or Google
  Maps, copy the coordinates, or open the full map pane for that row. A pin on the map has
  the same menu. Coordinates leave Tinker only when you click one of these.

## [0.1.13] - 2026-09-24

### Added
- **A welcome window on first launch.** Tinker now greets a new install with its penguin
  and three ways in, one click each: connect to a PostgreSQL, MySQL or MariaDB server, open
  a SQLite file, or restore connections from a backup made on another Mac. Beneath them are
  what Tinker promises about passwords and writes, and the crash-report opt-in. It shows
  once, only while there are no connections yet.

### Fixed
- Turning on crash reports during the first run takes effect at once, not only after the
  next launch.

## [0.1.12] - 2026-09-23

### Changed
- **A connections backup seals its connections too.** A backup written now carries a sealed
  copy of the connections and folders beside the passwords, and a restore refuses one whose
  readable part has been edited — a host pointed elsewhere, TLS turned off. Backups from
  0.1.10 and 0.1.11 still open.
- **`SELECT … FOR UPDATE` and friends count as writes.** A SELECT that locks the rows it
  reads, or calls a built-in that changes something (`nextval`, `setval`,
  `pg_terminate_backend`…), is held in a transaction on production and refused on a
  read-only connection, like any other write.

### Fixed
- **Edits made while a write was on the server are no longer lost or undone wrongly.** An
  edit made during a Put Back could be left unwritten, and Undo of a quick second edit to the
  same cell could restore the value from before the first. Writes now run in order, each
  re-read before the next.
- Undoing a delete works when the key is `GENERATED ALWAYS AS IDENTITY` (PostgreSQL), and on
  MySQL a new row's key is taken from the reported number only when the key is the
  auto-increment column.
- A query tab gives its connection back after turning a result page or writing an edit,
  so a few tabs paging through results no longer hold the whole pool.
- A backup no longer leaves out passwords the Keychain refused to give; it says which. A
  restore names the connections it could not finish, keeps your folders under "Keep mine",
  and does not let a SQLite connection create an empty file at a path this Mac lacks.
- The date picker gives an empty `timestamptz` the Mac's offset, no longer writes today over
  a value it cannot read, and on a new row stays closed once closed.
- An enum menu or a foreign-key picker writes to the row it was opened on, even if the page
  was re-read meanwhile.
- A hidden column keeps its width when another is resized; a heading sorts again after a
  column has been dragged.
- A MySQL `#` comment no longer hides a statement's first keyword from EXPLAIN, the pager or
  the driver.

## [0.1.11] - 2026-09-23

### Changed
- **A query tab moved to another connection is on that connection.** The window title, the
  status bar, ⌘T, Disconnect, Close and Export all went on naming the connection the tab
  was opened on. Moving a tab, or pointing a PostgreSQL tab at another database, now asks
  first when it would roll back an open transaction or drop uncommitted edits, and cannot
  happen while a statement is still running.
- **A held transaction says whether it has anything to commit.** With auto-commit off, a
  plain SELECT now shows TRANSACTION · NO WRITES rather than a warning about unsaved data;
  its tooltip says what the server is still holding.

### Fixed
- **Put Back no longer overwrites a newer change.** Putting back an older write replaced
  whatever had happened to the row since, by a later edit or by someone else; it is now
  refused, as the confirmation always promised.
- **A deleted row is put back whole, or not offered.** Undoing a delete from a query that
  selected only some columns brought the row back with the rest at their defaults. It is
  now offered only when every column was loaded, and generated columns are left to the
  server.
- **A script's `USE` or `search_path` stays in effect.** In `USE staging; DELETE FROM t`
  the DELETE ran in the database the tab's picker named. The tab now follows a statement
  that moves its session.
- Put Back is not offered inside an open transaction, where it was marked done before
  anything was committed, nor while a statement is running.
- A write made on one connection or database can no longer be put back through another
  after the tab has moved.
- Resizing a column of a result with repeated column names (`SELECT * FROM a JOIN b`) no
  longer closes the app.
- The date picker no longer writes an unchanged value when closed with Return, no longer
  writes into another row after the page is re-read, and shows a value in its own time
  zone rather than the Mac's.
- `WITH … SELECT … INTO` is treated as a write.
- Restoring connections with the backup's settings takes effect at once instead of after
  the next launch. A damaged or altered backup is refused rather than crashing the app or
  reading another app's Keychain items.
- A duplicated connection keeps its own SSH password and key passphrase when the original
  is deleted.
- The transaction badge no longer claims uncommitted changes after a transaction ended by
  a typed COMMIT, an implicit commit or a lost connection.

## [0.1.10] - 2026-09-19

### Added
- **Connections can be backed up and restored.** Setting up a second Mac meant typing every
  host, port, user and option again. File › Back Up Connections… now writes one `.think`
  file holding every connection — TLS, SSH with its jump host, options, colour, the
  production and read-only marks — together with the sidebar folders, their order and
  whether they were open. File › Restore Connections… puts it all back, and so does
  opening the file from Finder or dropping it on the window.
- **Passwords travel with the backup, sealed.** The SSH passwords and key passphrases too.
  They are encrypted with AES-GCM under a key derived from a passphrase you type, 600,000
  PBKDF2 rounds, and the file's own header is authenticated along with them, so a secrets
  box taken from another backup will not open in this one. Everything else stays plain
  JSON, so a backup can be read, compared and kept; the file is written readable by you
  alone. The Keychain remains the only place a secret lives unsealed.
- A restore matches connections by identity rather than by name, so the same backup
  restored twice changes nothing unless you ask for the backup's version to win. It never
  connects to a server, and a production connection comes back marked production.

## [0.1.9] - 2026-09-19

### Added
- **A query tab runs in any database of its PostgreSQL server.** The tab's second pop-up
  used to offer only the schemas of the database the connection opens, so a server with
  eight databases read "public" and nothing else. It is now one list of `database ›
  schema`: every database of the server, with the one the tab sits on opened out into its
  schemas. Choosing another opens that database's own session — PostgreSQL cannot change
  database on an open connection — and the completion list, the history and the result
  grids follow it there. MySQL keeps its list of databases, where `USE` is all it takes.

### Changed
- **A new query tab waits to be used before it connects.** ⌘T on an idle window took the
  first stored connection and read its schemas straight away, waking a server nobody had
  asked about. The tab now reaches out only when it is used: its pop-up opened, a
  statement run, a word typed. Until then the database pop-up says "Choose…". The
  connection pop-up still fills at once, because it needs nothing from any server.

### Fixed
- **The status bar names the database the tab in front runs in.** The window said
  "postgres" while the tab ran in `tinker_test`: both the subtitle and the status bar read
  the connection's own database. They now ask the tab, and fall back to the connection's
  only when the tab has none of its own. A file connection keeps naming its file.
- **A held connection goes back to the session it came from,** whatever the tab has been
  pointed at since.

## [0.1.8] - 2026-09-18

### Added
- **A written edit can be taken back.** With auto-commit on, an edit reached the server
  before the hand left the keyboard and there was nothing left to undo. Every write now
  carries its own way back: the status line names the last one and offers Undo, ⌘Z takes
  it back once nothing is pending, and a popover lists what the tab has written, each
  entry with Put Back. The statements that restore the old values are worked out before
  the write runs — while the rows still hold what is about to be replaced — and they run
  under the same one-row check a commit does, so a row that changed again in the meantime
  is refused rather than overwritten. Query result grids have it too.
- **A date, time or timestamp cell opens its picker over the cell.** ↩, a double-click,
  ⌥↓ or the context menu; the server's own text sits above the calendar for anything the
  picker cannot spell, and the two routes end at the same spelling.

### Changed
- **The grid says what it is about to do.** The cell editor opens with the caret at the
  end rather than the whole value selected, ending an edit that changed nothing writes
  nothing, and emptying a cell that held a value is asked about once while auto-commit is
  on. An editable cell outlines itself under the pointer.
- **Add Row and Delete Row moved to the foot of the grid,** beside the row count they act
  on; the delete names its own damage ("Delete 3 Rows"). Auto-commit is now a pill that
  reads as the mode it is.
- **Charts tell their categories apart.** Bars and pie slices take a hue from an
  eight-colour palette chosen separately for light and dark surfaces and checked for
  colour-blind separation; a line, an area or a scatter keeps one colour, because it draws
  one series.
- **The query bar carries names only for what runs.** Run, Run Selected and Run All keep
  their labels; Explain, Beautify and Split are icons with their shortcut in the tooltip.
  The window toolbar drops the six unlabelled glyphs that repeated them.

### Fixed
- **A production connection no longer opens a transaction for a read.** `SELECT 1` on a
  production tab used to leave TRANSACTION OPEN, a Commit button for a statement that
  changed nothing, and a connection sitting idle in a transaction. A transaction now waits
  for a write, or for auto-commit being turned off deliberately.
- **Column dividers can be grabbed.** They are handles six points either side, they show
  themselves under the pointer, and the header drags the column itself. A press on a
  heading that moved is a drag, not a click, so a missed grab no longer re-sorts a table
  and fetches the page again — which is what made resizing feel broken in a table tab and
  fine in a query tab.

## [0.1.7] - 2026-09-17

### Changed
- **A new app icon:** the origami penguin, facing right, on an ice-blue plate. It carries
  all four macOS appearances — light, dark, clear and tinted — from the one piece of
  artwork.

### Fixed
- **MariaDB keeps its own badge when the connection is closed.** MySQL and MariaDB share a
  dialect and often a port, so the sidebar only knew which engine it was drawing once a
  session had connected — and it forgot again on quit. A closed MariaDB connection
  therefore showed MySQL's dolphin, which on a sidebar of closed connections means always.
  The connection now remembers what the server said it was. It is still the server's own
  word: neither the port nor the connection's name is treated as evidence, so a connection
  never yet opened shows the dolphin until it is opened once.

## [0.1.6] - 2026-09-17

### Added
- **Events, for MySQL and MariaDB.** Every database on a MySQL-family connection has an
  Events branch listing what the server has scheduled, with an editor for creating,
  altering, enabling and dropping them, and the server's own `SHOW CREATE EVENT` behind
  Source. Before saving, the editor reads the server's scheduler and says whether anything
  will actually run: off, which an account with the privilege can turn on from here, or
  DISABLED, which was fixed at server start and needs a restart. Turning it on uses `SET
  PERSIST` on MySQL 8.0 and later so it survives one, and says so plainly when the server
  will forget it instead. An edit that did not touch the schedule does not re-state it, so
  an event written in another time zone cannot be moved by a change to its comment, and a
  schedule already in the past is pointed out rather than saved in silence.
- **A Chart tab after Rows.** Any result with something to measure can be drawn as a bar,
  line, pie, scatter or area chart, with a category, an aggregate, and hovering that reads
  out the point under the pointer. A key is not a measurement: a primary key, a uuid, or a
  column named `id` or ending in `_id` is offered as a label and never as a value. When a
  chart is drawn from a page of a larger result it says "N of M rows", so a partial sum
  cannot read as the total.
- **The editor can sit beside its results** instead of above them, from a setting.
- **Collation travels between MySQL servers.** A structure sync or transfer between two
  MySQL-family servers keeps each column's character set and collation instead of dropping
  them. The names are checked against the receiving server first, because MariaDB accepts
  MySQL's `utf8mb4_0900_ai_ci` while MySQL refuses MariaDB's `utf8mb4_uca1400_ai_ci`.
  Across engines it cannot come along at all, and that is now noted once per table naming
  both halves rather than once per text column.
- **The structure designer offers the types the server has**, including a PostgreSQL enum
  someone defined, read from the server rather than from a built-in list.
- **A new app icon**, and engine marks drawn to look like their engines — an elephant, a
  dolphin, a seal for MariaDB, a feather for SQLite — with MariaDB told apart from MySQL by
  the server's own flavour rather than by its port.

### Fixed
- **A row added by hand is editable in every column at once.** Each cell used to need its
  own double-click, and Tab moved the selection without opening anything.
- **A connection that will not leave its transaction is dropped rather than pooled.**
  Cancelling a run interrupts the statement, so the cleanup rollback failed and the
  connection went back into the pool still inside its transaction — where the next use of
  it would implicitly commit the abandoned work on MySQL, or join it on PostgreSQL.
- **Reformatting a selection leaves the selection over the new text**, so running it
  straight afterwards runs the statement that is there rather than a truncated one.
- **The selected tab no longer bleeds into the title bar.**

## [0.1.5] - 2026-09-14

### Added
- **Enum and SET columns are picked, not typed.** Editing an enum cell opens its values in a
  menu over the cell, with the current one ticked; a MySQL SET gets checkboxes and an Apply
  button. The inspector's Cell and Row panes offer the same controls. A value typed or
  pasted that is not one of the column's values is refused before anything is written, and
  the message names the values that are.
- **Rows paste straight in from a spreadsheet or a CSV.** ⌘V in the grid pastes. Lines with
  as many values as the table has columns — or under a first line naming the columns, in
  any order and without the auto-increment key — are added as new rows, each value in its
  own column; fewer values fill cells from the one selected, as before. Excel's quoted
  cells, line breaks inside a cell and CRLF line ends come through, and a comma inside one
  value does not split it. With auto-commit on the rows are written at once; on a
  production connection they wait for Commit like any other edit.

### Fixed
- **Pasting a table finishes.** Confirming the structure review brought the Paste sheet
  back empty instead of copying the rows, so a paste never completed. The review now opens
  over the sheet, and the paste runs to its result in the same place.
- **A MySQL paste lands in the chosen database** when the connection has no default
  database. It failed with "No database selected".
- **A pasted table no longer carries a foreign key to a table that is not there.** Pasting
  one table into another database copied its key to a parent the target did not have:
  MySQL then refused every new row in the copy, and PostgreSQL refused the paste. A key now
  comes along when its table is part of the paste or already exists on the target, and is
  otherwise left out and named under "Left out of the paste".
- **The structure review shows every statement in full**, in a box that scrolls, instead of
  the first few cut off in the subtitle.
- **Copied cells keep their tabs and line breaks.** They are quoted the way a spreadsheet
  quotes them rather than turned into spaces, so a copy pastes back whole.

## [0.1.4] - 2026-09-12

### Fixed
- **The sidebar no longer hangs off the left edge of the window.** At a narrow window the
  pane beside it asked for more room than there was, the split view took that room out of
  the sidebar, and the sidebar's content — which will not lay out below its own minimum —
  was drawn over the window's edge, so "database" read as "tabase". Four panes did it: the
  bar above every pane, the objects list, the server's sessions, users and settings, and the
  query builder, whose three panes wanted 1144 pt between them and so spilled the sidebar at
  every width the app allowed. Each of them now narrows and scrolls sideways instead.
- **The objects list starts at the Name column again.** It was wider than a narrow pane, and
  a vertical scroller centres what it cannot fit, which pushed the first column off the
  pane's leading edge.

### Changed
- **The window can be made narrower: 800 pt instead of 960.** Enough to tile it to half a
  laptop screen, which is what a minimum width is for.
- **The inspector belongs to the tab, not the workspace.** Opening it to read a row of a
  table used to open it beside every query result too, where nothing in the query tab could
  close it again. Each tab keeps its own, and the query bar has its own switch for it.
- **A bar with more controls than fit scrolls sideways.** It used to squeeze the labels
  until they wrapped; now they keep their width, and nothing — a transaction's Commit and
  Rollback included — is lost off the edge.

## [0.1.3] - 2026-09-12

### Added
- **A new version tells you the way everything else on macOS does.** An update found on the
  daily schedule arrives as a notification instead of Sparkle's window opening over your
  work; click it to see what changed and install it. A check you start yourself still opens
  the window straight away. Permission to notify is asked for when you turn the
  automatic-check switch on, and never before.
- **"Choose from referenced table" in the inspector's Row pane.** A foreign key could be
  picked from a list in the Cell pane but not in the form beside it.

### Fixed
- **Typing in the SQL editor no longer makes the text flicker.** Every keystroke repainted
  the whole editor twice: the view's font was written over the entire document on each
  change, which laid the page out again and dropped the highlighter's bold and italic runs,
  and the highlighting pass reset every attribute before colouring them back. The font is
  now written only when it changed, the pass writes only what is not already right, and the
  caret's line band is invalidated instead of the page. Measured while typing a character
  every 0.9 s: 383 points of the editor repainted per keystroke before, 112 after.
- **An edit in the Row pane is saved when you leave the field.** It committed only on
  Return, so a value typed and then clicked away from was dropped without a word.
- **No more UPDATE for a row nobody edited.** The Row pane decided a field had changed by
  comparing against a rendering the field was never filled from, so every untouched array or
  geometry column read back as edited — and with auto-commit on, that was written to the
  server.
- **A column the grid will not write is no longer offered for typing.** A query result's
  computed column looked editable and refused only once Return was pressed.
- **Profile and Status start at the top left.** Both floated in the middle of their pane
  when the table was smaller than the space it had.

### Removed
- **The Text pane.** It rendered a whole result into a single text view, which hung the app
  on anything large; the grid is what results are for.

## [0.1.2] - 2026-09-11

### Changed
- **The review's fixes (ADR-0040 to ADR-0045).** The connection pool no longer hands out a
  connection that is still being reset, or waits for ever when every connection is busy; a
  lost connection is reconnected on the next use, or, when a transaction was open, waits for
  Reconnect in the sidebar. Results stream under back-pressure on PostgreSQL and SQLite, so
  a slow read of a million rows is a few batches in memory. Idle connections are kept alive
  and a dead one is replaced before a tab needs it.
- **Keys back on the spec.** ⌘⌫ sets NULL (it deleted rows), ⌘− deletes rows, ⌘+ adds a
  row, ⌘⇧R rolls back (it ran the selection; that is ⌘⌃R now), ⌘⇧W closes the window. A
  delete under auto-commit asks first; sort, filter, paging, Refresh, closing a tab and
  quitting ask before discarding uncommitted edits or an open transaction.
- **Values the server reads back as the same value.** PostgreSQL `money` (`12.34`, not
  `1234`), `float4` (`0.1`, not `0.10000000149011612`), MySQL `BIT` (bound as its bytes),
  MySQL zero dates (their text, not NULL), SQLite `affectedRows` (the statement's own rows,
  not its cascades). A `statement_timeout` shows the server's message instead of "Cancelled".
- **Measured, not eyeballed.** The grid's first page and paging memory are measured with
  `XCTMetric` and signposts; backends are terminated mid-query in tests; dumps read every
  table under one snapshot. The editor stays responsive on a ten-megabyte script; export
  writes off the main thread.
- **Operable.** The app logs to the unified log under `com.thinkfree.Tinker`; Settings ›
  Diagnostics › Copy Diagnostics assembles a bug report. `dbcli` reads passwords from the
  environment. `Scripts/ci.sh --strict` refuses a green run that skipped anything; the
  smoke test only ever uses a `tinker_test` connection. The release build number is the
  project's, and a release needs its CHANGELOG section.
- **Nothing left deferred (ADR-0047).** Pending edits follow their row across a sort,
  a page move or a refresh, and so does undo; the grid no longer asks to discard them
  first. MySQL results stream under back-pressure like the other engines. A cancel can
  no longer land on the statement that came next. Pasting objects to another server
  shows the CREATE, ALTER and DROP statements it rebuilt and asks before running them.
  A batch that returns several result sets shows each one, with a picker. At the memory
  cap the banner offers Load more, Export the rest… and Stop. A PostgreSQL `time with
  time zone` crosses to MySQL or SQLite as text instead of failing. The grid draws its
  cells itself: a scroll stop on a wide result costs a third of what it did, and a
  refresh a fifth; both are now measured in the real table view by app-hosted tests. A
  MySQL connection killed under a statement over TLS is reported as lost, so the session
  replaces it instead of showing an SSL error.

## [0.1.1] - 2026-09-11

### Added
- **Help that exists.** Help › Tinker Help (⌘?) opens a window of built-in pages — getting
  started, connections, browsing and editing data, the SQL editor, structure, tools, every
  keyboard shortcut, updates and diagnostics — with a search field. The Help menu also
  offers Keyboard Shortcuts, Release Notes, Report an Issue… and Tinker on GitHub.
- **Updates that work.** Check for Updates… is live: the project carries the release feed
  (the latest GitHub release's `appcast.xml`) and the Sparkle public key, `Scripts/release.sh`
  signs each DMG and writes the appcast, and `--publish` creates the GitHub release that
  carries them. Settings › Diagnostics shows the running version and offers automatic daily
  checks, off by default. The Sparkle keys were set in the project as `INFOPLIST_KEY_*`
  settings, which Xcode only honours for keys it knows, so no build ever carried them; they
  live in `App/Info.plist` now.
- **Connection pickers name the folder.** Every place that lists connections — the query
  tab's pop-up, Dump, Import SQL File, Data Transfer, Data and Structure Synchronization,
  Paste, Structure Sync, the command palette — shows `Localhost › MySQL` rather than
  `MySQL`, adds `user@host` when two still read the same, and marks production with `PROD`.
- **Foreign keys read like names.** A foreign-key cell shows what it points at beside the
  key — `1 · Ada` — resolved one batched query per page and cached. Editing such a cell
  offers **Choose from Referenced Table…** (context menu, `⌥↓`, or Choose… in the
  Inspector): a popover that searches the referenced table by a label column on the server,
  fifty rows at a time, with the current value shown, NULL when allowed, and a remembered
  choice of label column. The chosen key goes through the ordinary edit path, so auto-commit
  and the production gate apply.
- **Views reopen in the Query Builder.** Creating a view from the builder remembers its
  canvas; **Open in Query Builder** on the view's Source tab brings it back for editing when
  the server's definition is unchanged, and **Save View** replaces it in place. A view made
  elsewhere is read back from its definition for the subset the canvas can draw (joins,
  aggregates, conditions, grouping, ordering, limits); anything beyond that — a subquery, an
  expression, nested condition groups — is named on the Source tab rather than approximated.

### Fixed
- **MySQL `tinyint(1)` no longer turns 2 into `true`.** The column is a boolean by convention
  only; 0 and 1 still read as false and true, and any other value keeps its number, on screen
  and when typed into the cell. The connection's "Treat tinyint(1) as boolean" switch turns
  the convention off entirely.
- **Structure: Done no longer loses a pending change.** Done only left editing, so a column
  added without pressing Preview stayed as an invisible pending edit that the next re-read
  of the table replaced. Done now shows the pending statements and leaves editing once they
  have run; a re-read keeps unsaved edits and says so only when the server's definition
  really changed.
- **Structure: the highlighted row is the one being edited.** A click inside a cell's text
  field never reached the row's tap gesture, so the highlight and the detail panel stayed on
  the previous row. The selection now follows the focused field, and changing a type,
  checkbox or key marks its row as well.
- **SSH key files work against current servers.** An RSA key was signed only as `ssh-rsa`
  (SHA-1), which OpenSSH 8.8 and later refuse, so every `id_rsa` failed with "SSH
  authentication failed". Keys are now offered as `rsa-sha2-512`, then `rsa-sha2-256`, then
  `ssh-rsa` for servers that know nothing newer, and the message names what was refused.
- Key files in the older PEM formats (`BEGIN RSA PRIVATE KEY`, `BEGIN EC PRIVATE KEY`,
  PKCS#8), with or without a passphrase, and ECDSA keys are read; before, the first was not
  recognised and the last was refused. Files Tinker cannot read say why and how to convert
  them (`ssh-keygen -p`).

### Added
- **SQLite.** A database file is a connection: drop a `.sqlite`, `.sqlite3`, `.db` or `.db3`
  file on the window, open it from Finder, or choose File › Open SQLite Database… (⌥⌘O),
  and it is connected, expanded and ready. The connection editor gains a file mode with
  Choose… and New…. Tables, structure, queries, the query builder, export, dump, import,
  data transfer and synchronisation work the same as on a server.
- The driver runs on the `libsqlite3` macOS ships, with one dedicated thread per open file,
  cancellation through `sqlite3_interrupt`, statement timeouts, and `lower()`/`upper()` that
  fold more than ASCII, so a quick search for `ÖRL` finds `wörld`.
- Foreign keys are enforced by default on SQLite connections, and Read-only is held by the
  file itself through `PRAGMA query_only`.
- Structure changes SQLite's `ALTER TABLE` cannot express are applied the way SQLite's own
  documentation prescribes, by rebuilding the table inside one transaction; the preview shows
  every statement.
- Dumps and imports carry SQLite trigger bodies whole, and turn foreign-key checks off and on
  around the data.
- `dbcli` accepts `sqlite:///path/to/file.db`.
- The test suite runs against a temporary SQLite database on every invocation, with no
  server and no configuration.

- **Data Transfer, Data Synchronization and Structure Synchronization work across
  engines.** Any connection can be the source or the target: MySQL to PostgreSQL,
  PostgreSQL to SQLite, and every other pairing. Tables are rebuilt in the target's own
  types with their keys, indexes and defaults; rows travel in the target's literals; a
  MySQL `int` compares equal to a PostgreSQL `integer` when structures are compared. What
  cannot cross — views, routines, triggers and check constraints, which are written in the
  source's SQL — stays behind and is listed by name when the transfer finishes.
- **The SQL editor completes functions.** Type `DA` and the list offers `DATE`,
  `DATE_FORMAT`, `DAY`, `DAYNAME`… with their signatures and categories, in the engine's
  own spelling; choosing one inserts `DATE()` with the cursor inside the parentheses. The
  catalog covers 281 MySQL, 291 PostgreSQL and 128 SQLite functions, and known functions
  are coloured in the editor.

### Changed
- A query tab on a production connection never auto-commits: the checkbox is replaced by a
  "manual commit" mark, and every write waits in a transaction for Commit or Rollback.
- Engine-specific panes say what an engine lacks instead of showing an empty page: SQLite
  has no users, sessions, stored routines or profiler, and the app says so.
- The status bar shows "Local file" for a database opened in-process, where a server
  connection shows whether its wire is encrypted.

## [0.1.0] — 2026-09-08

The first release. Apple silicon only, macOS 14 or later.

### Added
- PostgreSQL and MySQL/MariaDB connections, with TLS modes, SSH tunnels with password,
  key-file and jump-host authentication, and passwords kept in the Keychain.
- A data grid that pages on the server, edits in place, previews every change as SQL and
  commits it in one transaction with primary-key `WHERE` clauses that verify exactly one
  row was touched.
- A SQL editor with highlighting, alias-aware completion, a formatter, statement-at-cursor
  execution, cancellation that reaches the server, and result panes for message, rows,
  profile and status.
- Production and read-only modes enforced on the server session, with typed-name
  confirmations for destructive actions.
- Objects overview, structure editor with structure sync, visual query builder, cell
  inspector with a map for geometry, and a server view for sessions, users and settings.
- Export to CSV, JSON, NDJSON, SQL and Excel; dump, import and transfer between databases,
  all streamed without holding the data in memory.

[Unreleased]: https://github.com/tammami/Tinker/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/tammami/Tinker/releases/tag/v0.1.0
