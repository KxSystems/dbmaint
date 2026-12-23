# DBMaint Module Release Notes

_This document provides the version history of the KDB-X DBmaint Module, detailing released versions, fixes, and improvements._

## 4.2.0

**Release Date**: 2026-12-23

### Fixes and Improvements

- `fnCol` accepts a function of several columns: pass ``(fn;`col1;`col2;...)`` in place of the function, and the result of `fn` applied to those columns replaces the column. For example, `` dbmaint.fnCol[`db;`quote;`mid;({0.5*x+y};`bid;`ask)] ``. A function on its own is still applied to the column. Any other general list fails with `EARGS`, and an input column must be listed in the `.d` file of each table directory. See [`fnCol`](reference.md#fncol).
- `fnCol`, `castCol`, `setAttr` and `rmAttr` fail with `ENOTFOUND` if the column has a file in a table directory but is not listed in its `.d` file. Before, they rewrote the file of a column that is not part of the table.
- `plan` reports the input columns of `fnCol` that are missing from a table directory, and the columns that `.d` does not list.

## 4.1.0

**Release Date**: 2026-12-17

### Fixes and Improvements

- New function `moveDomain`: moves the enumerated columns of a splayed or partitioned table to another sym file, in every partition, for example to give the table a sym file of its own. The columns are re-enumerated into a staging directory while the table stays as it is, then moved into place in one burst, and moved back if a move fails. Hooks let you pause the writer, hold queries and make readers read the sym file. See [`moveDomain`](reference.md#movedomain).
- New error code `ECHANGED`: `moveDomain` found a partition written after it was staged.
- `plan` supports `moveDomain`.

## 4.0.0

**Release Date**: 2026-12-14

### Fixes and Improvements

- `addCol` enumerates a symbol default against the sym file of the table, instead of always against `sym`. See [Choosing the sym file](reference.md#choosing-the-sym-file).
- `addTab` and `addCol` fail with `EDOMAIN` instead of creating a `sym` file in a database that has sym files but none named `sym`, and `addCol` fails if the given domain differs from that of the table. Set the new option `domaincheck` to `0b` to skip these checks.
- `addTab` no longer writes enumerations of the schema as they are: their indexes refer to the domain in memory, which need not match the sym file on disk. They are enumerated against the chosen sym file, or written as symbols to a flat table. Foreign keys are kept.
- `plan` reports the `EDOMAIN` conflicts of `addTab` and `addCol`, and names the sym file they would enumerate against.
- `fnCol` and `castCol` enumerate a result of symbols against the sym file of the column in each partition, instead of writing plain symbols to a splayed or partitioned table. A column that is not enumerated gets the sym file `addCol` would choose. `setAttr` and `rmAttr` keep the representation of the column. See [`fnCol`](reference.md#fncol).
- `fnCol`, `castCol`, `setAttr` and `rmAttr` write the new column to the staging directory and move it over the old one, so a failed write leaves the column unchanged. For a nested column, the old files are kept in the trash directory and moved back if a move fails. See [Order of operations](reference.md#order-of-operations).
- New health check `checkEnumDomains`: a column enumerated against different sym files in different partitions, which makes queries treat the same symbol as different values. See [Health Check Functions](reference.md#health-check-functions).
- New function `checkHealth`: runs all health checks on every table, or on the given tables, and returns a table of results instead of failing on the first problem. Pass `` `checkEnumDomains `` in its `exclude` parameter to skip the check that reads the whole database. See [`checkHealth`](reference.md#checkhealth).
- `checkColFiles` and `checkDotDEquality` skip the partitions without the table, which `checkTabExistence` reports, instead of failing with an OS error.
- `plan` supports `fixFlatEnums`.
- Fix: `addCol` on a flat table rewrote it uncompressed unless `compparam` was given. It now keeps the compression of the file unless `compparam` is given.
- Fix: `checkColFiles`, and the warnings of `plan`, reported the `##` file of a nested enumerated column as an unknown column file.

## 3.1.0

**Release Date**: 2026-12-13

### Fixes and Improvements

- New function `symStats`: the number of symbols in each sym file, the number the database uses, and their ratio. Columns can be enumerated against different sym files, see `.Q.ens`. See [Sym File Functions](reference.md#sym-file-functions).
- New health check `checkFlatEnums`: lists the columns of flat tables that are enumerated against a sym file. Such columns are usually an oversight, for example a saved query result of a partitioned table. See [`checkFlatEnums`](reference.md#checkflatenums).
- New function `fixFlatEnums`: replaces these enumerations with symbols. Foreign keys, keys, nested columns and compression are kept. See [`fixFlatEnums`](reference.md#fixflatenums).

## 3.0.0

**Release Date**: 2026-12-04

### Fixes and Improvements

- Safer order of operations: if a change stops part way, the database can still be loaded. See [Order of operations](reference.md#order-of-operations).
    - Additions are made in the most recent partition last, removals there first.
    - `addCol`, `copyCol` and `addMissingCols` write column files before `.d` lists them. `.d` is replaced with `set` instead of being appended to.
    - `delCol` removes the column from all `.d` files before it deletes any column file.
    - `renameCol` hard-links the new column name, rewrites `.d`, then deletes the old name, so the column is never missing.
    - `addTab` and `copyTab` build new table directories in a `dbmaint.staging$` directory and move them into place in one rename.
    - `delTab` moves table directories to a `dbmaint.trash$` directory before it deletes them.
- Functions that change the database return the paths of the tables they changed. See [Return values and errors](reference.md#return-values-and-errors).
- Error messages start with a stable error code, for example `EEXIST: Column price exists in db/2026.04.01/trade`.
- New function `plan`: a read-only preflight that lists the resolved partitions and paths in execution order, and the conflicts the operation would hit. See [Preflight](reference.md#preflight).
- Progress logging, with a default logger from the KX Logging module. New functions `setLogger` and `getLogger` set and get the logger.
- Files are copied, linked and checked with the OS module, and moved with `mv` run through `os.proc.start` (the OS module has no rename), instead of `system` commands. Copies keep the compression of the files. Copies and moves of partitions now run in parallel.
- Tests use the KX Unit Test module, and cover segmented databases, integer partitions, date restrictions, logging and the order of operations.
- fix: segmented databases (`par.txt`) failed with a `rank` error. Relative paths in `par.txt` are resolved from the database root, as the KDB-X loader does, not from the working directory.
- fix: `addMissingCols` filled missing columns with nested values instead of typed nulls (and empty items for nested columns).
- fix: `addMissingCols` replaced existing column files that `.d` did not list (or all columns, if `.d` was missing) with nulls. It checks the reference and all partitions first, and fails with `EEXIST` or `ENOTFOUND`, for example if the reference lacks a column file that its `.d` lists.
- fix: `addCol`, `delCol`, `renameCol` and `copyCol` check that every partition has a `.d` before they change any partition. `addCol` enumerates a symbol default after the checks, so a rejected call no longer adds the symbol to the domain.
- fix: `castCol` to `"string"` failed.
- fix: `castCol`, `setAttr` and `rmAttr` failed when passed a list of dates.
- fix: `addCol` validated the table name instead of the new column name.
- fix: `fnCol` (therefore `castCol`, `setAttr` and `rmAttr`) wrote a column of a different count, or a dictionary, which made the table unreadable. It fails with `ELENGTH` now, before writing.
- fix: `fnCol`, `castCol`, `setAttr` and `rmAttr` ignored a date selector on a flat or splayed table and changed the whole column. They fail with `ETABLETYPE` now.
- fix: functions fail with `ENOTFOUND` if the database has no partitions for the table, instead of returning without a change (`checkTabExistence` returned `1b`).
- fix: `delCol` fails with `ELASTCOL`, before changing anything, if it would remove the only column of a table. The database could not be loaded after that.
- fix: `listCols` failed on segmented databases and picked the wrong partition of an integer-partitioned database. It finds partitions like the other functions.
- fix: `reorderCols` fails with `EDUP` if a column is listed twice. It wrote the duplicate to `.d`.
- fix: `delCol` on a flat table did not preserve compression.
- fix: `checkDotDEquality` returns `0b` for tables that are not partitioned.
- fix: existence checks treat an empty directory as existing.
- NUC: `addTab` fails with `ENAME` for a table name that is not valid, for example one ending in `$`, which the loader skips.
- NUC: `addTab` fails with `EEXIST` if the name is used by a table of any type (flat, splayed, or in any partition), instead of overwriting or shadowing it. It fails with `ETABLETYPE` for an unknown table type, which was treated as `partitioned`.
- NUC: error messages have an error code prefix. Code that matches error messages exactly needs to be updated.
- NUC: the OS module is required. The Logging module is required unless you set your own logger with `setLogger`.

## 2.0.0

**Release Date**: 2026-04-23

### Fixes and Improvements

- Flat table support.
- Compression support.
- New health check functions: `checkTabExistence`, `checkColFiles`, and `checkDotDEquality`.
- Pre-modification health check prevents partial overwrites.
- Errors are raised explicitly instead of being silently ignored.
- New table function: `copyTab`.
- Improved documentation.
- `addCol` fails if the column already exists.
- `reorderCols` also accepts a single column name.
- Improved secondary thread handling.
- fix: `addMissingCols`, `fnCol` (therefore `castCol`, `setAttr`, and `rmAttr`) preserve compression.
- fix: `addCol` and `addMissingCols` properly handle nested columns.
- fix: `copyCol`, `delCol` and `renameCol` properly handle anymap columns.
- fix: partition directories ending with `$` are ignored.
- fix: `renameTab`, `renameCol`, and `copyCol` tolerate whitespace in directory/file names.
- NUC: `addTab` API change.
- NUC: `addTab` writes input data untouched (does not apply `0#`).
- NUC: `addCol` API change — the 5th parameter is now a dictionary instead of a symbol enumeration file.

## 1.0.0

**Release Date**: 2026-02-27

### Fixes and Improvements

The DBMaint module was developed based on [dbmaint.q](https://github.com/KxSystems/kdb/blob/master/utils/dbmaint.md). Key changes include:

- Clearer function and variable names, adopting camel case for consistency.
- Support for splayed, partitioned, and segmented databases.
- Enhanced compatibility with nested column types.
- Parallel processing capabilities for large datasets.
- The `addCol` function no longer requires a symbol domain for new columns of non-symbol types.
- The `fnCol`, `castCol`, `setAttr`, `rmAttr` functions now accept an optional parameter to specify partitions to consider.
