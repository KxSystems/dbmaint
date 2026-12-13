# DBMaint Module

KDB-X databases require ongoing maintenance as datasets evolve and schemas change. This module provides utility functions for kdb+ database tables, designed for use with [flat](https://code.kx.com/kdb-x/how_to/interact_with_databases/object.html), [splayed](https://code.kx.com/kdb-x/how_to/interact_with_databases/splayed-tables.html), [partitioned](https://code.kx.com/kdb-x/how_to/interact_with_databases/partition.html) and [segmented](https://code.kx.com/kdb-x/how_to/interact_with_databases/segment.html) tables. Think of these as on-disk equivalents of built-in q table functions: for example, `xcol` applies to in-memory tables, while `dbmaint.renameCol` applies to persisted tables.

The module provides four categories of utility:

1. **Health check functions**: Identify synchronization issues between partitions or between column files and column order (`.d`) files.
1. **Table-level functions**: Handle structural changes like adding, deleting, renaming tables or reordering columns of a table.
1. **Column-level functions**: Manage individual column names, attributes, and data transformations.
1. **Sym file functions**: Report how much of each sym file the database uses, and remove enumerations from flat tables.

![DBMaint module demo: addCol, castCol, renameCol, setLogger, plan](dbmaint-module.gif)

!!! warning
    Before using these functions on a production database, it is strongly recommended to test them on a sample database. You can create one using the [buildPersistedDB](https://github.com/KxSystems/datagen/blob/main/docs/references/capmkts.md#quickstart) function from the [KX Datagen](https://code.kx.com/kdb-x/modules/datagen/overview.html) module.

After modifying an existing database, reload it with `\l .` to apply changes to the active session.

## Loading the Module

Ensure the module and its dependencies, the [OS](https://code.kx.com/kdb-x/modules/os/os.html) and [Logging](https://code.kx.com/kdb-x/modules/logging/overview.html) modules, are [installed](./install.md) and available on `QPATH`.

```q
dbmaint:use`kx.dbmaint
```

## Return values and errors

Every function that changes the database returns the paths (file symbols) of the tables it changed: the file of a flat table, the directory of a splayed table, or the table directories of a partitioned table, sorted by partition. `renameTab` and `copyTab` return the paths under the new name, and `delTab` returns the paths it deleted. `fnCol`, `castCol`, `setAttr`, `rmAttr` and `addMissingCols` leave out the partitions they did not need to change, so they return an empty list if nothing changed.

```q
q)dbmaint.setAttr[`:db;`trade;`size;`g]
`:db/2026.04.01/trade`:db/2026.04.02/trade`:db/2026.04.03/trade
q)dbmaint.setAttr[`:db;`trade;`size;`g]
`symbol$()
```

When a function fails, it signals an error whose message starts with an error code, followed by a description:

```q
q)dbmaint.renameCol[`:db;`trade;`size;`price]
'EEXIST: Column price exists in db/2026.04.01/trade
```

| Code | Meaning |
|------|---------|
| `EARGS` | Wrong number of parameters. |
| `ENAME` | The new table or column name is not a valid name. |
| `ESAME` | The new name or column order is the same as the current one. |
| `ENOTFOUND` | A table, column, `.d` or file does not exist, or the database has no partitions for the table. |
| `EEXIST` | The target table, column or file already exists. |
| `ELASTCOL` | `delCol` would remove the only column of a table. Use `delTab` to delete the table. |
| `ELENGTH` | The function passed to `fnCol` (or `castCol`, `setAttr`, `rmAttr`) did not return a list with the same count as the column. |
| `EDUP` | The same column appears more than once in the new column order. |
| `ETABLETYPE` | The function does not apply to this type of table. |
| `ECOLFILES` | Column files do not match the column order file (`.d`). Health checks only. |
| `EDOTD` | Column order files differ between partitions. Health checks only. |
| `EFLATENUM` | A flat table has a column enumerated against a sym file. Health checks only. |
| `ETYPE` | A file named as a sym file is not a symbol list. |
| `ELOGGER` | The logger passed to `setLogger` is not valid. |
| `ECMD` | An external command (copy or move) failed. The description includes its error output. |
| OS error code, for example `ENOENT` or `EACCES` | A file system call of the [OS module](https://code.kx.com/kdb-x/modules/os/os.html#file-system-functions) failed. The code is the one the OS module reports, so it can differ between platforms. |

To branch on the code, trap the error and take the text before the first colon:

```q
code:{`$first ":" vs x}
r:@[dbmaint.addCol .; (`:db;`trade;`side;0b); {(`err; code x; x)}]
if[`err ~ first r; if[`EEXIST ~ r 1; -1 "side already added"]]
```

Errors that q raises itself, such as `'type` for a parameter of the wrong type or an OS error reported by `set`, have no code.

## Logging

Every function that changes the database logs its progress: the call and its parameters, each partition it processes, each step it completes in a partition, and finally whether the call completed or failed. If a process stops in the middle of a change, the log shows which steps completed and which partitions still need them.

```txt
2026.12.03D13:47:45.011713190 info PID[1396838] HOST[myhost] renameCol[`:db; `trade; `size; `qty] started
2026.12.03D13:47:45.011831339 info PID[1396838] HOST[myhost] Phase 1/3: linking qty to size
2026.12.03D13:47:45.012493334 info PID[1396838] HOST[myhost] Linked qty to size in db/2026.04.02/trade
...
2026.12.03D13:47:45.014116358 info PID[1396838] HOST[myhost] renameCol completed in 0D00:00:00.002358776
```

By default, the module creates a logger with `createLog` of the [KX Logging module](https://code.kx.com/kdb-x/modules/logging/overview.html) the first time it logs. This logger writes `info` and `warn` messages to standard output and `error` messages to standard error. Partitions are processed in parallel when q runs with secondary threads (`-s`), so messages about different partitions can interleave.

### `setLogger`

Sets the logger used by all DBMaint functions.

```q
dbmaint.setLogger logger
```

`logger` is a dictionary with `info`, `warn` and `error` keys, each a function that takes a string. A logger created by the Logging module meets this. If the logger also has a `debug` function, DBMaint uses it to log each file it writes, moves, links or deletes.

!!! note "Logger functions run in secondary threads"
    DBMaint calls the logger from secondary threads when q runs with `-s`, so the logger functions must not update global variables. Writing to a file or a standard stream is allowed.

Write the log to a file instead of the console, including `debug` messages:

```q
lg:use`kx.log
logger:lg.createLog[]
logger.remove[1;`trace`debug`info`warn]
logger.remove[2;`error`fatal]
logger.add[hopen `:dbmaint.log;`debug`info`warn`error`fatal]
logger.setlvl `debug
dbmaint.setLogger logger
```

Turn logging off:

```q
dbmaint.setLogger ([info:{[x]}; warn:{[x]}; error:{[x]}])
```

### `getLogger`

Returns the logger used by DBMaint functions, creating the default logger if none was set.

```q
dbmaint.getLogger[]
```

For example, show only warnings and errors from the default logger:

```q
dbmaint.getLogger[][`setlvl] `warn
```

## Order of operations

A change to a splayed or partitioned table touches many files, and no file system can change them all in one step. DBMaint orders the steps so that, if the process stops part way, the database can still be loaded and queried, following the rules in [Atomicity, integrity, and durability](https://code.kx.com/kdb-x/how_to/interact_with_databases/atomicity.html#changing-a-schema-in-place):

- A column file is written before `.d` lists it, and removed from `.d` before it is deleted.
- `.d` is always replaced with `set`, never appended to.
- In a partitioned database, the most recent partition decides which tables and columns the database has. Additions are made in the most recent partition **last**, and removals there **first**. The other partitions are processed in parallel.
- A new table directory (`addTab`, `copyTab`) is written to a staging directory and then moved into place with a single rename.
- A deleted table directory (`delTab`) is first moved to a trash directory with a single rename, then deleted.

The staging and trash directories are `dbmaint.staging$` and `dbmaint.trash$` in the root of the database, or in the root of each segment of a segmented database. Their names end with `$`, so the loader ignores them, and they are on the same file system as the tables, so the moves are renames. DBMaint removes them when a call completes.

| Function | Order of steps |
|----------|----------------|
| `addTab` | Write each partition's table to the staging directory and move it into place, the most recent partition last. |
| `delTab` | Move each partition's table to the trash directory, the most recent partition first. Then delete the trash. |
| `renameTab` | Rename the table in each partition, the most recent partition last. |
| `copyTab` | Copy each partition's table to the staging directory and move it into place, the most recent partition last. |
| `reorderCols` | Replace `.d` in each partition. |
| `addCol`, `copyCol` | In each partition, write the column file(s), then replace `.d`. The most recent partition last. |
| `addMissingCols` | In each partition, write all missing column files, then replace `.d` once. The most recent partition last. |
| `delCol` | Remove the column from `.d` in every partition, the most recent partition first. Then delete the column files. |
| `renameCol` | Hard-link the column file(s) under the new name in every partition. Then rename the column in `.d` in every partition. Then delete the old names. |
| `fnCol`, `castCol`, `setAttr`, `rmAttr` | Replace the column file in each partition with `set`. |

Changes to flat tables replace a single file with `set`, which is atomic.

!!! warning "`renameTab` is an exception"
    A table is visible under the name it has in the most recent partition. `renameTab` renames the older partitions first, so if it stops part way, the table is still visible under its old name, but the renamed older partitions are missing from it, and a query that spans them fails or returns incomplete data. Running `renameTab` again fails, because the old name is missing in some partitions and the new name exists in others. To recover, use the log to find the partitions already renamed, then either:

    * **Finish**: rename the table directory in each remaining partition from the old name to the new name, the most recent partition last, with an operating system rename. Do not rename into an existing directory.
    * **Roll back**: rename the table directory in each renamed partition from the new name back to the old name.

    Stop the processes that query the table first, or reload them afterwards.

!!! warning "Not every intermediate state is complete"
    The order keeps the database loadable, but a stopped change is still incomplete: for example, a column added to only some partitions is not visible yet, and a partitioned table renamed in only some partitions is visible under its old name with gaps. Use the log to find the partitions that were not processed and finish the change. Leftover column files that `.d` does not list are ignored by the loader. Delete them, together with any leftover `dbmaint.staging$` or `dbmaint.trash$` directory, before you run the same call again.

!!! note "Databases that are being queried"
    DBMaint deletes the old files (for example the old names of a renamed column) as soon as the new ones are in place. A process that loaded the database before the change may still read the old files, so stop or reload such processes, as described in [changing a database that is being queried](https://code.kx.com/kdb-x/how_to/interact_with_databases/atomicity.html#changing-a-database-that-is-being-queried).

## Preflight

`plan` is a read-only preflight. It takes the name of a function and the parameters you would pass to it, and changes nothing. It resolves the partitions with the same discovery and ordering as the function, runs the checks the function would run, and returns one row per path.

```q
dbmaint.plan[op;args]
```

| Parameter | Type | Description |
|-----------|------|-------------|
| `op` | `symbol` | `addTab`, `delTab`, `renameTab`, `copyTab`, `reorderCols`, `addCol`, `delCol`, `renameCol`, `copyCol`, `fnCol`, `castCol`, `setAttr`, `rmAttr` or `addMissingCols`. |
| `args` | `list` | The parameters of that function, for example `(`:db;`trade;`side;0b)` for `addCol`. |

The result is a table:

| Column | Description |
|--------|-------------|
| `step` | Order in which the function processes the path. For `fnCol`, `castCol`, `setAttr` and `rmAttr` the partitions run in parallel, so the order is only the partition order. |
| `path` | The table file or table directory the function would change. |
| `action` | What the function does there, in order. |
| `status` | `` `ok ``, `` `warning `` or `` `conflict ``. The function fails if any row is a conflict. A warning is a problem of the table that the function does not check, for example a column file that `.d` does not list, so the function would run. |
| `detail` | For a conflict, the error the function would signal, with its [error code](#return-values-and-errors). `addMissingCols` lists the columns it would add. |

If no partition is found, the result has a single conflict row with `ENOTFOUND`.

```q
q)dbmaint.plan[`renameCol;(`:db;`trade;`size;`price)]
step path                        action                                                  status   detail
-----------------------------------------------------------------------------------------------------------------------------
1    :db/2026.04.01/trade        "link the new name, rename in .d, delete the old name"  conflict "EEXIST: Column price exists in db/2026.04.01/trade"
2    :db/2026.04.02/trade        "link the new name, rename in .d, delete the old name"  conflict "EEXIST: Column price exists in db/2026.04.02/trade"
```

`plan` runs the same checks as the function, including the number of parameters, and reports their errors as conflicts.

`plan` checks the table structure. It does not check the values you pass, for example the data of `addTab` or what a function passed to `fnCol` returns, and it cannot see problems that only appear while writing, such as permissions or a full disk.

## Health Check Functions

Use the health check functions on partitioned tables.

- `checkTabExistence`: Checks if a table exists in all partitions of a database.
- `checkColFiles`: Checks table directories if column order files (`.d`) match column file list.
- `checkDotDEquality`: Checks all table partitions if column order files (`.d`) are the same.
- `checkFlatEnums`: Checks that no flat table in the database root has a column enumerated against a sym file. See [`checkFlatEnums`](#checkflatenums).

All health check functions except `checkFlatEnums` accept two parameters:

- path to the database root (string, symbol or file symbol)
- table name.

`checkFlatEnums` takes only the path to the database root, because it checks every flat table.

They return `1b` if the check passes and signal an error that describes the problem otherwise. `checkColFiles` returns `0b` for flat tables, and `checkDotDEquality` returns `0b` for tables that are not partitioned, because the checks do not apply to them.

Example usages:

```q
dbmaint.checkTabExistence["db"; `quote]
```

```q
dbmaint.checkDotDEquality[`db; `trade]
```

```q
dbmaint.checkFlatEnums`:db
```

## Table Functions

These functions operate at table level.

### `addTab`

Adds a new table to a database. Fails with `EEXIST` if the name is already used by a table of any type: a flat or splayed table in the database root, or a table in any partition. Fails with `ETABLETYPE` if `tabletype` is not `flat`, `splayed` or `partitioned`.

```q
dbmaint.addTab[`db;tname;schema;tabletype]
```

#### Parameters

| Parameter | Type                        | Description                                      |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `tname`   | `symbol`                   | Table name.                                     |
| `schema`  | `table`                    | Schema of the new table.                        |
| `tabletype` | `flat`, `splayed`, `partitioned` | Type of the table. |
| `opt`  | `dict`                   | Optional: extra parameters. Possible keys<br> - domain (symbol): sym file domain name (default: ``` `sym```).<br> - compparam (triple or dictionary of triples): Compression parameter passed to `set` (default: `0 0 0i`) |

#### Example

Add the `quote` table to the database:

```q
dbmaint.addTab["db"; `quote; ([] sym:`$(); ap:"f"$(); bp:"f"$()); `partitioned]
```

Add `master` as a flat table to the database using compression gzip

```q
dbmaint.addTab[`:db;`master; ([] sym:`$(); description:(); cusip:`$()); `flat; ([compparam: 17 2 6])]
```

### `delTab`

Deletes a table from a database.

```q
dbmaint.delTab[`db;tname]
```

#### Parameters

| Parameter | Type                        | Description                                      |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `tname`   | `symbol`                   | Table name.                                     |

#### Example

Delete the `trade` table:

```q
dbmaint.delTab[`db;`trade]
```

### `renameTab`

Renames a table.

```q
dbmaint.renameTab[`db;old;new]
```

#### Parameters

| Parameter | Type                        | Description                                      |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `old`     | `symbol`                   | Current table name.                             |
| `new`     | `symbol`                   | New table name.                                 |

#### Example

Rename the `trade` table to `quote`:

```q
dbmaint.renameTab[`db;`trade;`quote]
```

### `copyTab`

Copies a table.

```q
dbmaint.copyTab[`db;src;dst]
```

#### Parameters

| Parameter | Type                        | Description                                      |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `src`     | `symbol`                   | Source table name.                             |
| `dst`     | `symbol`                   | Destination table name.                                 |

#### Example

Copy the `trade` table to `tradeBackup`:

```q
dbmaint.copyTab[`db;`trade;`tradeBackup]
```

### `reorderCols`

Reorders the columns across all partitions of a table.

```q
dbmaint.reorderCols[`db;tname;order]
```

#### Parameters

| Parameter | Type                        | Description                                      |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `tname`   | `symbol`                   | Table name.                                     |
| `order`   | `symbol`, `symbol[]`        | New column order (some or all columns).         |

#### Example

Reorder the columns of the `trade` table so that `sym`, `time`, and `price` appear first:

```q
dbmaint.reorderCols[`db;`trade;`sym`time`price]
```

## Column Functions

These functions operate at individual column level.

### `addCol`

Adds a column to a database table.

```q
dbmaint.addCol[`db;tname;cname;default]
```

or with extra parameters

```q
dbmaint.addCol["db";tname;cname;default;opt]
```

#### Parameters

| Parameter | Type                        | Description                                      |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `tname`   | `symbol`                   | Table name.                                     |
| `cname`   | `symbol`                   | Column name.                                    |
| `default` | `any`                      | Default value for the column.                   |
| `opt`  | `dict`                   | Optional: extra parameters. Possible keys<br> - domain (symbol): sym file domain name (default: ``` `sym```).<br> - compparam (triple): Compression parameter passed to `set` (default: `0 0 0i`) |

#### Examples

Add a new column (`newCol`) to the `trade` table with a default value of 10:

```q
dbmaint.addCol[`:db;`trade;`newCol;10]
```

Add a new column (`newSymCol`) to the `trade` table, within all partitions under `db`, with a default value of `` `abc``, enumerated against `mySym`:

```q
dbmaint.addCol[`db;`trade;`newSymCol;`abc;([domain: `mySym])]
```

Add a new column (`newCol`) to the `quote` table with a default value of 3.14 using gzip compression

```q
dbmaint.addCol[`:db;`quote;`newCol;3.14;([compparam: 17 2 6])]
```

You can also add nested columns, such as strings:

```q
dbmaint.addCol[`:db;`trade;`message;"no message"]
```

### `delCol`

Deletes a column from a database table. Fails, before changing anything, if it is the only column of the table in any partition: use [`delTab`](#deltab) to delete the table.

```q
dbmaint.delCol[`db;tname;cname]
```

#### Parameters

| Parameter | Type                        | Description                                      |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `tname`   | `symbol`                   | Table name.                                     |
| `cname`   | `symbol`                   | Column name.                                    |

#### Example

Delete the column `oldCol` from the `trade` table:

```q
dbmaint.delCol[`db;`trade;`oldCol]
```

### `renameCol`

Renames a column across all partitions of a table.

```q
dbmaint.renameCol[`db;tname;old;new]
```

#### Parameters

| Parameter | Type                        | Description                                      |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `tname`   | `symbol`                   | Table name.                                     |
| `old`     | `symbol`                   | Current column name.                            |
| `new`     | `symbol`                   | New column name.                                |

#### Example

Rename the `size` column to `sizeRenamed` in the `trade` table:

```q
dbmaint.renameCol[`db;`trade;`size;`sizeRenamed]
```

### `fnCol`

Applies a function to a column across all partitions of a table. The function must return a list with the same count as the column (not an atom, dictionary or table), otherwise the call fails with `ELENGTH` before that partition is written. Partitions are processed in parallel, so partitions processed before the failure keep their new values.

```q
dbmaint.fnCol[`db;tname;cname;fn]
```

#### Parameters

| Parameter | Type                        | Description                                   |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.             |
| `tname`   | `symbol`                   | Table name.                                    |
| `cname`   | `symbol`                   | Column name.                                   |
| `fn`      | `function`                 | Unary function to apply to the column.         |
| `dates`   | `date\|date[]`             | Optional: date(s) to restrict to. Only for partitioned tables: a flat or splayed table fails with `ETABLETYPE`, because it has no partitions to select. Fails with `ENOTFOUND` if none of the dates is a partition of the table. |

#### Examples

Multiply the `price` column in the `trade` table by 2:

```q
dbmaint.fnCol["db";`trade;`price;2*]
```

Negate the trade prices for yesterday

```q
dbmaint.fnCol[`db;`trade;`price;neg;.z.D-1]
```

Make the characters in the `alpha` column of the `trade` table uppercase:

```q
dbmaint.fnCol[`:db;`trade;`alpha;upper]
```

### `castCol`

Casts a column to a specified type.

```q
dbmaint.castCol[`db;tname;cname;typ]
```

#### Parameters

| Parameter | Type            | Description                                     |
|-----------|-----------------|-------------------------------------------------|
| `db`      | `fileSymbol`    | Path to the database root.                      |
| `tname`   | `symbol`        | Table name.                                     |
| `cname`   | `symbol`        | Column name.                                    |
| `typ`     | `short\|char\|symbol\|string` | Type to cast the column to. Pass `"string"` to cast to strings. |
| `dates`   | `date\|date[]`        | Optional: date(s) to restrict to.         |

#### Example

Cast the `size` column in the `trade` table to a `float`:

```q
dbmaint.castCol[`db;`trade;`size;"f"]
```

### `setAttr`

Sets an attribute on a column.

```q
dbmaint.setAttr[`:db;tname;cname;attrb]
```

#### Parameters

| Parameter | Type                        | Description                                    |
|-----------|----------------------------|-------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.              |
| `tname`   | `symbol`                   | Table name.                                     |
| `cname`   | `symbol`                   | Column name.                                    |
| `attrb`   | `symbol`                   | Attribute (`s`, `u`, `p`, `g`).                 |
| `dates`   | `date\|date[]`        | Optional: date(s) to restrict to.                    |

#### Example

Apply the parted attribute to the `sym` column in the `trade` table:

```q
dbmaint.setAttr[`db;`trade;`sym;`p]
```

### `rmAttr`

Removes an attribute from a column.

```q
dbmaint.rmAttr["db";tname;cname]
```

#### Parameters

| Parameter | Type                        | Description                                    |
|-----------|----------------------------|-------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.              |
| `tname`   | `symbol`                   | Table name.                                     |
| `cname`   | `symbol`                   | Column name.                                    |
| `dates`   | `date\|date[]`             | Optional: date(s) to restrict to.               |

#### Example

Remove the attribute from the `sym` column in the `trade` table:

```q
dbmaint.rmAttr[`db;`trade;`sym]
```

### `copyCol`

Copies a column across all partitions of a table.

```q
dbmaint.copyCol[`db;tname;srcCol;dstCol]
```

#### Parameters

| Parameter | Type                        | Description                                      |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `tname`   | `symbol`                   | Table name.                                     |
| `srcCol`  | `symbol`                   | Name of the column to copy.                     |
| `dstCol`  | `symbol`                   | Name of the new column to create.               |

#### Example

Copy the `size` column to a new column called `sizeCopy` in the `trade` table:

```q
dbmaint.copyCol[`db;`trade;`size;`sizeCopy]
```

### `addMissingCols`

Adds missing columns across all partitions of a table. Before it writes anything, it checks every target partition and the reference. It fails with `ENOTFOUND` if a `.d` is missing or the reference lacks a column file that its `.d` lists, and with `EEXIST` if a file of a missing column exists but `.d` does not list it, because that file would be overwritten with nulls. Run the [health checks](#health-check-functions) and repair such partitions first.

```q
dbmaint.addMissingCols["db";tname;goodTdir]
```

#### Parameters

| Parameter  | Type        | Description                                      |
|------------|-------------|------------------------------------------------|
| `db`       | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `tname`    | `symbol`     | Table name.                                     |
| `goodTdir` | `string`, `symbol` or `fileSymbol` | Path to a table directory that contains all required columns. |

#### Example

Add any missing columns to the `trade` table that exist in the `2025.12.17` partition but are missing from other partitions:

```q
dbmaint.addMissingCols[`:db;`trade;"db/2025.12.17/trade"]
```

### `listCols`

Lists all column names of the specified table. For partitioned tables it reads the most recent partition, and only that partition has to contain the table.

```q
dbmaint.listCols[`db;tname]
```

#### Parameters

| Parameter | Type                        | Description                                      |
|-----------|----------------------------|------------------------------------------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root.                      |
| `tname`   | `symbol`                   | Table name.                                     |

#### Returns

(`symbol[]`) Column names.

#### Example

List the columns of the `trade` table:

```q
q)dbmaint.listCols[`db;`trade]
`time`sym`size`price`company`moves
```

## Sym File Functions

### `symStats`

Returns basic statistics of the sym files of a database: how many symbols each sym file holds and how many of them the database uses. A low ratio shows a sym file that has grown with symbols no column refers to any more, and is a candidate for [compaction](https://code.kx.com/kdb-x/how_to/interact_with_databases/symfiles.html#compact-a-sym-file). `symStats` changes nothing.

```q
dbmaint.symStats[db]
dbmaint.symStats[db;symfiles]
```

`symStats` reads every column listed in `.d` of every splayed table in the database root and of every table in every partition (including the segments of a segmented database), and every column of the flat tables in the database root. Columns can be enumerated against different sym files (see [`.Q.ens`](https://code.kx.com/kdb-x/ref/dotq.html#ens-enumerate-against-domain)), so each enumerated column counts toward the sym file it is enumerated against. Nested columns are searched to any depth, for enumerated vectors and atoms. Null enumerations are not counted. Foreign keys are enumerated against a table, not a sym file, so they are left out. It reads all symbol columns of the database, so on a large database it takes as long as reading them.

#### Parameters

| Parameter  | Type                               | Description |
|------------|------------------------------------|-------------|
| `db`       | `string`, `symbol` or `fileSymbol` | Path to the database root. |
| `symfiles` | `symbol` or `symbol[]`             | Optional: names of the sym files in the database root to restrict to. A sym file that no column refers to is listed only if you name it here. |

#### Returns

(`table`) One row per sym file, sorted by name or in the order of `symfiles`:

| Column    | Description |
|-----------|-------------|
| `symfile` | Name of the sym file. |
| `total`   | Number of symbols in the sym file (`count sym`). Null if columns are enumerated against a sym file that does not exist. |
| `used`    | Number of symbols of the sym file that enumerated columns refer to. |
| `ratio`   | `used` divided by `total`. |

It fails with `ENOTFOUND` if a sym file named in `symfiles` does not exist, and with `ETYPE` if it is not a symbol list.

#### Example

Every symbol of the sample database is in use:

```q
q)dbmaint.symStats`:db
symfile total used ratio
------------------------
sym     69    69   1
```

Deleting the `trade` table leaves symbols in the sym file that no column refers to:

```q
q)dbmaint.delTab[`:db;`trade];
q)dbmaint.symStats`:db
symfile total used ratio
----------------------------
sym     69    51   0.7391304
```

A table enumerated against a sym file of its own gets its own row. Pass sym file names to restrict the result:

```q
q)`:db/news/ set .Q.ens[`:db; ([] headline: `$("Rates hold";"Chip rally";"Rates hold")); `newsSym];
q)dbmaint.symStats`:db
symfile total used ratio
----------------------------
newsSym 2     2    1
sym     69    51   0.7391304
q)dbmaint.symStats[`:db;`newsSym]
symfile total used ratio
------------------------
newsSym 2     2    1
```

### `checkFlatEnums`

Checks that no flat table in the database root has a column enumerated against a sym file. It returns `1b` if the check passes, and otherwise fails with `EFLATENUM`, listing the columns as `table.column`.

```q
dbmaint.checkFlatEnums[db]
```

Only splayed and partitioned tables need enumerations. Their columns are memory-mapped, and mapping needs fixed-width items, so each symbol is stored as an index into the sym file. A flat table is loaded whole, and plain symbol columns serialize without a sym file. An enumerated column in a flat table therefore has no benefit and is usually an oversight: a query result of a splayed or partitioned table keeps its enumerations, and saving it with `set` writes them to the file. The flat table then cannot be read without the sym file, and a [sym file compaction](https://code.kx.com/kdb-x/how_to/interact_with_databases/symfiles.html#compact-a-sym-file) that does not rewrite it corrupts it.

Foreign keys (columns enumerated against a keyed table) are deliberate, so they are not reported. Simple and nested columns are checked, and keyed tables are checked in both their key and value columns.

| Parameter | Type                               | Description |
|-----------|------------------------------------|-------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root. |

#### Example

Save a query result as a flat table, then check the database:

```q
q)\l db
q)`:lastpx set select last price by sym from trade where date=last date;
q)dbmaint.checkFlatEnums`:.
'EFLATENUM: Enumerated column(s) in flat table(s), fix with fixFlatEnums: lastpx.sym
```

### `fixFlatEnums`

Replaces the enumerations against sym files in the flat tables of the database root with symbols, so the tables no longer depend on the sym file. Columns that `checkFlatEnums` does not report are not changed: foreign keys stay enumerated. Keys, nested columns and compression are kept, and a null enumeration becomes the null symbol.

```q
dbmaint.fixFlatEnums[db]
```

| Parameter | Type                               | Description |
|-----------|------------------------------------|-------------|
| `db`      | `string`, `symbol` or `fileSymbol` | Path to the database root. |

#### Returns

(`fileSymbol[]`) Paths of the flat tables it rewrote. Empty if there was nothing to fix.

It fails with `ENOTFOUND`, before it rewrites any table, if a column is enumerated against a sym file that does not exist.

#### Example

Continuing the example above:

```q
q)dbmaint.fixFlatEnums`:.
,`:./lastpx
q)dbmaint.checkFlatEnums`:.
1b
q)\l .
q)type each flip key lastpx
sym| 11
```
