// Tests of the dbmaint module.
// Usage: q test.q <dbdir> [-debug]
// Requires the kx.test, kx.datagen, kx.os and kx.log modules.

t: use`kx.test;
dbmaint: use`..dbmaint;
([buildPersistedDB]): use`kx.datagen.capmkts;
os: use`kx.os;
kxlog: use`kx.log;

// The test module evaluates test code in its own namespace, so the shared state lives in .dbt.
.dbt.m: dbmaint;
.dbt.os: os;
.dbt.log: kxlog;
.dbt.build: buildPersistedDB;
.dbt.db: hsym `$first .z.x;
.dbt.start: 2026.04.01;
.dbt.end: 2026.04.03;
.dbt.dates: .dbt.start + til 1 + .dbt.end - .dbt.start;
.dbt.tpaths: {.Q.dd[.dbt.db;] each .dbt.dates,\:x};
.dbt.logFile: hsym `$(1_string .dbt.db),".log";
.dbt.quiet: ([info:{[x]}; warn:{[x]}; error:{[x]}]);

// @brief Recursively delete a file or directory if it exists.
.dbt.rmrf:{[p] if[not ()~key p; if[not p~k:key p; .z.s each .Q.dd[p;] each k]; hdel p]};

// @brief Recursively copy a file or directory.
.dbt.copy:{[src;dst] .dbt.os.proc.start[("cp";"-R";1_string src;1_string dst);::];};

// @brief Change the permission bits of a file or directory.
.dbt.chmod:{[mode;p] .dbt.os.proc.start[("chmod";mode;1_string p);::];};

// @brief Generate a test database with partitioned trade and splayed daily tables.
// @param mastertype symbol Type of the master table, `flat or `splayed.
.dbt.init:{[mastertype]
    .dbt.rmrf .dbt.db;
    .dbt.build[.dbt.db; ([tbls: `trade`daily; start: .dbt.start; end: .dbt.end; mastertype])];
 };

// @brief Run a function and return its error message, or its result if it does not fail.
.dbt.err:{[f] @[f;::;{x}]};

// @brief True if a function fails with an error that starts like msg. q truncates long error messages.
.dbt.errPrefix:{[f;msg] e: .dbt.err f; $[10h ~ type e; e ~ count[e] sublist msg; 0b]};

// @brief True if a function fails with an error that starts with pfx.
.dbt.errStarts:{[f;pfx] e: .dbt.err f; $[10h ~ type e; pfx ~ count[pfx] sublist e; 0b]};

// @brief True if no staging or trash area is left in a directory.
.dbt.noAux:{[dir] not any key[dir] like "dbmaint.*"};

// @brief Run a function with a logger that writes "level message" lines to a file. Returns the lines.
.dbt.withLog:{[f]
    .dbt.rmrf .dbt.logFile;
    h: hopen .dbt.logFile;
    l: .dbt.log.createLog[];
    l[`remove][1;`trace`debug`info`warn];
    l[`remove][2;`error`fatal];
    l[`add][h;`info`warn`error];
    l[`addfmt][`levelmsg;"$l $m\n"];
    l[`setfmt] `levelmsg;
    .dbt.m.setLogger l;
    @[f;::;{x}];
    .dbt.m.setLogger .dbt.quiet;
    hclose h;
    read0 .dbt.logFile
 };

// @brief Write sym files to the database root and run a function with them defined as enumeration domains.
// @param doms dict Sym file names mapped to their symbols.
// @param f function Function that writes enumerated data.
.dbt.withDomains:{[doms;f]
    {.Q.dd[.dbt.db;x] set y}'[key doms; value doms];
    @[`.;;:;]'[key doms; value doms];
    r: @[{(1b;x[])}; f; {(0b;x)}];
    ![`.;();0b;key doms];
    $[r 0; r 1; 'r 1]
 };

// @brief Generate a database with columns enumerated against the sym files dom1, dom2 and the missing dom3,
// nested enumerated columns, and a foreign key to the keyed table kt.
.dbt.initDomains:{[]
    .dbt.rmrf .dbt.db;
    .dbt.withDomains[`dom1`dom2!(`a`b`c`d;`p`q`r`s)] {
        .Q.dd[.dbt.db;`kt] set kt:: ([k: `x`y] v: 1 2);
        .Q.dd[.dbt.db;`ref`] set ([] s: `dom1$`c`c; v: 1 2);
        .Q.dd[.dbt.db;`fl] set ([] s: `dom2$`p`p; f: `kt$`x`y);
        .Q.dd[.dbt.db;`2026.01.01`t`] set ([] s: `dom1$`a`a; n: (`dom2$`q`r; `dom2$()); m: (`dom1$enlist`b; `dom2$enlist`p));
        .Q.dd[.dbt.db;`2026.01.02`t`] set ([] s: `dom1$`a`b; n: (`dom2$enlist`q; `dom2$`q`q); m: (`dom1$`a`b; `dom1$()));
        dom3:: enlist `z;
        .Q.dd[.dbt.db;`2026.01.01`u`] set ([] s: `dom3$enlist`z);
        delete kt, dom3 from `.};
 };

t.setDefaults ([verbose: 0b]);


t.feature`logger

t.assertMatch[{`info`warn`error`setlvl inter key .dbt.m.getLogger[]}; `info`warn`error`setlvl; ([name: "default logger is created by kx.log"])]
t.assertError[{.dbt.m.setLogger 1}; "ELOGGER: Logger must be a dictionary"; ([name: "logger must be a dictionary"])]
t.assertError[{.dbt.m.setLogger ([info:{[x]}])}; "ELOGGER: Logger must have info, warn and error functions"; ([name: "logger must have info, warn and error"])]
t.assertMatch[{.dbt.m.setLogger .dbt.quiet; .dbt.m.getLogger[]}; .dbt.quiet; ([name: "getLogger returns the logger set by setLogger"])]

t.before[{.dbt.init`flat}]
t.assertMatch[{
    lines: .dbt.withLog {.dbt.m.addCol[.dbt.db;`daily;`newCol;42]};
    (first lines; last lines like "info addCol completed in *")};
  ("info addCol[",(.Q.s1 .dbt.db),"; `daily; `newCol; 42] started"; 1b);
  ([name: "start and completion are logged"])]
t.assertMatch[{
    lines: .dbt.withLog {.dbt.m.addCol[.dbt.db;`daily;`newCol;42]};
    last lines};
  "error addCol failed: EEXIST: kdb+ object newCol found at: ", 1_string .Q.dd[.dbt.db;`daily];
  ([name: "failure is logged"])]
t.assertError[{.dbt.m.addCol[.dbt.db;`daily;`newCol;42]};
  "EEXIST: kdb+ object newCol found at: ", 1_string .Q.dd[.dbt.db;`daily];
  ([name: "error is signalled to the caller after it is logged"])]
t.assertTrue[{
    lines: .dbt.withLog {.dbt.m.addTab[.dbt.db;`big; ([] a: til 1000); `splayed]};
    first[lines] ~ "info addTab[",(.Q.s1 .dbt.db),"; `big; <table of 1000 rows>; `splayed] started"};
  ([name: "table parameters are summarised in the log"])]


t.feature`checkTabExistence
t.before[{.dbt.init`flat}]

t.assertTrue[{.dbt.m.checkTabExistence[.dbt.db; `master]}; ([name: "flat table"])]
t.assertTrue[{.dbt.m.checkTabExistence[.dbt.db; `daily]}; ([name: "splayed table"])]
t.assertTrue[{.dbt.m.checkTabExistence[1_string .dbt.db; `trade]}; ([name: "partitioned table, db as string"])]
t.assertTrue[{.dbt.errPrefix[{.dbt.m.checkTabExistence[.dbt.db; `quote]}; "ENOTFOUND: kdb+ object not found at: ", ", " sv 1_' string .dbt.tpaths`quote]}; ([name: "table missing from all partitions"])]
t.assertError[{.dbt.rmrf .Q.dd[.dbt.db; .dbt.start,`trade]; .dbt.m.checkTabExistence[.dbt.db; `trade]};
  "ENOTFOUND: kdb+ object not found at: ", 1_string .Q.dd[.dbt.db; .dbt.start,`trade];
  ([name: "table missing from a partition"])]


t.feature`checkColFiles
t.before[{.dbt.init`splayed}]

t.assertTrue[{.dbt.m.checkColFiles[.dbt.db; `master]}; ([name: "splayed table with nested column"])]
t.assertTrue[{.dbt.m.checkColFiles[.dbt.db; `trade]}; ([name: "partitioned table"])]
t.assertError[{.dbt.copy[.Q.dd[.dbt.db;`master`cusip]; .Q.dd[.dbt.db;`master`cusip2]]; .dbt.m.checkColFiles[.dbt.db; `master]};
  "ECOLFILES: Unknown column file(s): cusip2"; ([name: "unknown column file"])]
t.assertError[{.dbt.rmrf .Q.dd[.dbt.db;`master`cusip2]; .dbt.copy[.Q.dd[.dbt.db;`master,`$"description#"]; .Q.dd[.dbt.db;`master,`$"foo#"]]; .dbt.m.checkColFiles[.dbt.db; `master]};
  "ECOLFILES: Unknown column file(s): foo"; ([name: "unknown nested column file"])]
t.assertError[{.dbt.rmrf .Q.dd[.dbt.db;`master,`$"foo#"]; .dbt.copy[.Q.dd[.dbt.db;.dbt.start,`trade`size]; .Q.dd[.dbt.db;.dbt.start,`trade`size2]]; .dbt.m.checkColFiles[.dbt.db; `trade]};
  "ECOLFILES: Unknown column file(s): size2"; ([name: "unknown column file in a partition"])]
t.assertError[{.dbt.rmrf .Q.dd[.dbt.db;.dbt.start,`trade`size2]; .dbt.rmrf .Q.dd[.dbt.db;`master`cusip]; .dbt.m.checkColFiles[.dbt.db; `master]};
  "ECOLFILES: Missing column file(s): cusip"; ([name: "missing column file"])]

t.feature`checkColFilesFlat
t.before[{.dbt.init`flat}]

t.assertFalse[{.dbt.m.checkColFiles[.dbt.db; `master]}; ([name: "not applicable to flat tables"])]

// A nested column of enumerations has a c# and a c## file.
t.feature`checkColFilesNestedEnum
t.before[{.dbt.initDomains[]}]

t.assertTrue[{.dbt.m.checkColFiles[.dbt.db; `t]}; ([name: "nested enumerated columns"])]
t.assertError[{
    .dbt.copy[.Q.dd[.dbt.db;`2026.01.01`t,`$"n##"]; .Q.dd[.dbt.db;`2026.01.01`t,`$"foo##"]];
    .dbt.m.checkColFiles[.dbt.db; `t]};
  "ECOLFILES: Unknown column file(s): foo"; ([name: "unknown ## file"])]

// ref is enumerated against dom1, t has a nested column with items enumerated against dom1 and dom2.
t.feature`checkEnumDomains
t.before[{.dbt.initDomains[]}]

t.assertTrue[{.dbt.m.checkEnumDomains[.dbt.db; `ref]}; ([name: "splayed table"])]
t.assertTrue[{.dbt.m.checkEnumDomains[.dbt.db; `u]}; ([name: "a missing sym file counts as one sym file"])]
t.assertFalse[{.dbt.m.checkEnumDomains[.dbt.db; `fl]}; ([name: "not applicable to flat tables"])]
t.assertError[{.dbt.m.checkEnumDomains[.dbt.db; `t]};
  "EMIXEDDOMAIN: Column(s) enumerated against several sym files: m (dom1, dom2)";
  ([name: "items of a nested column enumerated against different sym files"])]
t.assertError[{
    .dbt.withDomains[`dom1`dom2`kt!(`a`b`c`d; `p`q`r`s; ([k: `x`y] v: 1 2))] {
        .Q.dd[.dbt.db;`2026.01.01`v`] set ([] s: `dom1$`a`b; f: `kt$`x`y);
        .Q.dd[.dbt.db;`2026.01.02`v`] set ([] s: `dom2$`p`q; f: `kt$`y`y)};
    .dbt.m.checkEnumDomains[.dbt.db; `v]};
  "EMIXEDDOMAIN: Column(s) enumerated against several sym files: s (dom1, dom2)";
  ([name: "partitions enumerated against different sym files, foreign keys are left out"])]

// initDomains: fl and kt are flat, ref splayed, t and u partitioned. fl has an enumerated column, u is missing from
// 2026.01.02 and a nested column of t is enumerated against dom1 and dom2.
t.feature`checkHealth
t.before[{.dbt.initDomains[]}]
.dbt.status:{[r;c;tn] first exec status from r where check=c, table=tn};

t.assertMatch[{exec distinct table from .dbt.m.checkHealth[.dbt.db] where not null table}; `fl`kt`ref`t`u;
  ([name: "every table, sym files are not tables"])]
t.assertMatch[{
    r: .dbt.m.checkHealth .dbt.db;
    .dbt.status[r;;]'[`checkFlatEnums`checkTabExistence`checkEnumDomains`checkDotDEquality`checkColFiles`checkEnumDomains;``u`t`ref`fl`ref]};
  `fail`fail`fail`na`na`ok;
  ([name: "each check reports its status"])]
t.assertMatch[{r: .dbt.m.checkHealth[.dbt.db;`u]; .dbt.status[r;;`u] each `checkColFiles`checkDotDEquality`checkEnumDomains};
  `ok`ok`ok;
  ([name: "a partition without the table is only reported by checkTabExistence"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.checkColFiles[.dbt.db;`nope]}; "ENOTFOUND: "]}; ([name: "checkColFiles fails for a table in no partition"])]
t.assertTrue[{
    r: .dbt.m.checkHealth .dbt.db;
    / like does not take two * wildcards
    (all {(x like "E*") and 0<count ss[x;": "]} each exec detail from r where status=`fail) and
        all 0<count each exec detail from r where status=`na};
  ([name: "a failure has the error of the check, a check that does not apply has the reason"])]
t.assertMatch[{
    r: .dbt.m.checkHealth[.dbt.db;();`checkEnumDomains];
    (`checkEnumDomains in r`check; count r)};
  (0b; 1+3*5);
  ([name: "exclude a check"])]
t.assertMatch[{distinct .dbt.m.checkHealth[.dbt.db;`ref;`checkFlatEnums`checkEnumDomains]`check};
  `checkTabExistence`checkColFiles`checkDotDEquality;
  ([name: "exclude a list of checks, checkFlatEnums included"])]
t.assertMatch[{select check, table from .dbt.m.checkHealth[.dbt.db;`t]};
  ([] check: `checkFlatEnums`checkTabExistence`checkColFiles`checkDotDEquality`checkEnumDomains; table: ``t`t`t`t);
  ([name: "one table"])]
t.assertMatch[{distinct .dbt.m.checkHealth[.dbt.db;`ref`t]`table}; ``ref`t; ([name: "a list of tables"])]
t.assertError[{.dbt.m.checkHealth[.dbt.db;();`checkNothing]}; "EARGS: Unknown health check(s): checkNothing";
  ([name: "unknown health check"])]
t.assertError[{.dbt.m.checkHealth[.dbt.db;();();1]}; "EARGS: one to three parameters must be passed to checkHealth";
  ([name: "wrong number of parameters"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.checkHealth .Q.dd[.dbt.db;`nodb]}; "ENOTFOUND: "]}; ([name: "database does not exist"])]

t.feature`checkHealthClean
t.before[{.dbt.init`splayed}]

t.assertTrue[{all .dbt.m.checkHealth[.dbt.db][`status] in `ok`na}; ([name: "a generated database passes"])]
t.assertMatch[{exec distinct table from .dbt.m.checkHealth[.dbt.db] where not null table}; `daily`master`trade;
  ([name: "every table of a generated database, the dictionary exnames is not a table"])]

t.feature`planFixFlatEnums
t.before[{.dbt.initDomains[]}]

t.assertMatch[{select path, status, detail from .dbt.m.plan[`fixFlatEnums; enlist .dbt.db]};
  ([] path: enlist .Q.dd[.dbt.db;`fl]; status: enlist `ok; detail: enlist "columns s");
  ([name: "one row per flat table, foreign keys are left out"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.checkFlatEnums .dbt.db}; "EFLATENUM: "]}; ([name: "plan does not change the database"])]
t.assertMatch[{.dbt.m.plan[`fixFlatEnums; (.dbt.db;`x)]`status}; enlist `conflict; ([name: "wrong number of parameters"])]
t.assertMatch[{
    .dbt.rmrf .Q.dd[.dbt.db;`dom2];
    r: .dbt.m.plan[`fixFlatEnums; enlist .dbt.db];
    (r`status; r`detail)};
  (enlist `conflict; enlist "ENOTFOUND: Sym file(s) not found: dom2");
  ([name: "missing sym file"])]
t.assertMatch[{
    .Q.dd[.dbt.db;`dom2] set `p`q`r`s;
    .dbt.m.fixFlatEnums .dbt.db;
    .dbt.m.plan[`fixFlatEnums; enlist .dbt.db]`action};
  enlist "nothing to do: no flat table has an enumerated column";
  ([name: "nothing to do after fixFlatEnums"])]


t.feature`checkDotDEquality
t.before[{.dbt.init`splayed}]

t.assertTrue[{.dbt.m.checkDotDEquality[.dbt.db; `trade]}; ([name: "equal .d files"])]
t.assertFalse[{.dbt.m.checkDotDEquality[.dbt.db; `daily]}; ([name: "not applicable to splayed tables"])]
t.assertError[{
    p: .Q.dd[.dbt.db;`2026.04.02`trade`.d];
    p set reverse get p;
    .dbt.m.checkDotDEquality[.dbt.db; `trade]};
  "EDOTD: .d mismatch at: ", 1_string .Q.dd[.dbt.db;`2026.04.02`trade];
  ([name: "mismatching .d file"])]


t.feature`flatEnums
t.before[{.dbt.init`flat}]
t.assertTrue[{.dbt.m.checkFlatEnums .dbt.db}; ([name: "flat master table of symbols"])]
t.assertMatch[{.dbt.m.fixFlatEnums .dbt.db}; `$(); ([name: "nothing to fix"])]

// Flat tables enumerated against sym and d2, with a foreign key to kt, a keyed table, a nested column and compression.
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.withDomains[`sym`d2`kt!(`a`b`c; `p`q; ([k: `x`y] v: 1 2))] {
        .Q.dd[.dbt.db;`plain] set ([] s: `a`b; v: 1 2);
        .Q.dd[.dbt.db;`simple] set ([] s: `sym$`a`c; v: 1 2);
        .Q.dd[.dbt.db;`keyed] set ([s: `sym$`b`a] n: (`d2$`p`q; `d2$()); f: `kt$`x`y);
        .Q.dd[.dbt.db;`fk] set ([] f: `kt$`x`y);
        (.Q.dd[.dbt.db;`comp];17;2;6) set ([] s: `sym!0 1 0N);
        .Q.dd[.dbt.db;`sp`] set ([] s: `sym$`a`b)};
    .dbt.fk: read1 .Q.dd[.dbt.db;`fk];
    .dbt.plain: read1 .Q.dd[.dbt.db;`plain]}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.checkFlatEnums .dbt.db};
    "EFLATENUM: Enumerated column(s) in flat table(s), fix with fixFlatEnums: comp.s, keyed.s, keyed.n, simple.s"]};
  ([name: "enumerated columns are listed, foreign keys and splayed tables are not"])]
t.assertMatch[{.dbt.m.fixFlatEnums .dbt.db}; .Q.dd[.dbt.db;] each `comp`keyed`simple; ([name: "fix returns the rewritten tables"])]
t.assertTrue[{.dbt.m.checkFlatEnums .dbt.db}; ([name: "check passes after the fix"])]
t.assertMatch[{get .Q.dd[.dbt.db;`simple]}; ([] s: `a`c; v: 1 2); ([name: "simple column"])]
t.assertMatch[{t: get .Q.dd[.dbt.db;`keyed]; (keys t; key[t]`s; value[t]`n; type value[t]`f; key value[t]`f)};
  (enlist `s; `b`a; (`p`q; `symbol$()); 20h; `kt);
  ([name: "keys and nested column, the foreign key is kept"])]
t.assertMatch[{(get .Q.dd[.dbt.db;`comp]; (-21!.Q.dd[.dbt.db;`comp])`algorithm)}; (([] s: `a`b`); 2i); ([name: "null enumeration and compression"])]
t.assertMatch[{(read1 .Q.dd[.dbt.db;`fk]; read1 .Q.dd[.dbt.db;`plain])}; (.dbt.fk; .dbt.plain); ([name: "other flat tables are not rewritten"])]
t.assertMatch[{type get .Q.dd[.dbt.db;`sp`s]}; 20h; ([name: "splayed tables keep their enumerations"])]
t.assertMatch[{.dbt.m.fixFlatEnums .dbt.db}; `$(); ([name: "second fix changes nothing"])]

t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.withDomains[`sym`dom3!(`a`b; enlist `z)] {
        .Q.dd[.dbt.db;`t1] set ([] s: `sym$`a`b);
        .Q.dd[.dbt.db;`t2] set ([] s: `dom3$enlist `z)};
    hdel .Q.dd[.dbt.db;`dom3];
    .dbt.t1: read1 .Q.dd[.dbt.db;`t1]}]
t.assertError[{.dbt.m.fixFlatEnums .dbt.db}; "ENOTFOUND: Sym file(s) not found: dom3"; ([name: "missing sym file"])]
t.assertMatch[{read1 .Q.dd[.dbt.db;`t1]}; .dbt.t1; ([name: "no table is rewritten if a sym file is missing"])]


t.feature`listCols
t.before[{.dbt.init`flat}]

t.assertError[{.dbt.m.listCols[.dbt.db; `nonExistingTab]};
  "ENOTFOUND: kdb+ object not found at: ", 1_string .Q.dd[.dbt.db; .dbt.end,`nonExistingTab];
  ([name: "non-existing table"])]
t.assertMatch[{.dbt.m.listCols[.dbt.db; `master]}; cols get .Q.dd[.dbt.db;`master]; ([name: "flat table"])]
t.assertMatch[{.dbt.m.listCols[.dbt.db; `daily]}; get .Q.dd[.dbt.db;`daily`.d]; ([name: "splayed table"])]
t.assertMatch[{.dbt.m.listCols[.dbt.db; `trade]}; get .Q.dd[.dbt.db;.dbt.end,`trade`.d]; ([name: "partitioned table"])]


t.feature`symStats
t.before[{
    .dbt.init`flat;
    .dbt.sym: .Q.dd[.dbt.db;`sym];
    .dbt.symUsed: count distinct raze {`long$distinct get x} each
        (raze .dbt.tpaths[`trade] .Q.dd\:/: `sym`ex), enlist .Q.dd[.dbt.db;`daily`sym]}]

t.assertMatch[{.dbt.m.symStats .dbt.db};
  ([] symfile: enlist `sym; total: count get .dbt.sym; used: .dbt.symUsed; ratio: .dbt.symUsed % count get .dbt.sym);
  ([name: "symbols of the partitioned and the splayed tables"])]
t.assertMatch[{.dbt.m.symStats 1_string .dbt.db}; .dbt.m.symStats .dbt.db; ([name: "database root as a string"])]
t.assertMatch[{
    n: count get .dbt.sym;
    .dbt.sym set get[.dbt.sym], `unused1`unused2;
    (first each .dbt.m.symStats[.dbt.db;`sym]`total`used) - (n;.dbt.symUsed)};
  2 0;
  ([name: "symbols that no column refers to are not used"])]
t.assertMatch[{
    .Q.dd[.dbt.db;`other] set `x`y;
    .dbt.m.symStats[.dbt.db;`other`sym]`symfile`used};
  (`other`sym; 0,.dbt.symUsed);
  ([name: "requested sym files in the requested order"])]
t.assertError[{.dbt.m.symStats[.dbt.db;`nope]}; "ENOTFOUND: Sym file(s) not found: nope"; ([name: "requested sym file does not exist"])]
t.assertError[{.dbt.m.symStats[.dbt.db;`master]}; "ETYPE: Not a sym file: master"; ([name: "requested sym file is a table"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.symStats[.Q.dd[.dbt.db;`nodb]]}; "ENOTFOUND: "]}; ([name: "database does not exist"])]

// Columns enumerated against several sym files, nested enumerations and foreign keys.
t.feature`symStatsDomains
t.before[{.dbt.initDomains[]}]

t.assertMatch[{.dbt.m.symStats .dbt.db};
  ([] symfile: `dom1`dom2`dom3; total: 4 4 0N; used: 3 3 1; ratio: 0.75 0.75 0n);
  ([name: "every sym file, foreign keys are left out, a missing sym file has null total"])]
t.assertMatch[{.dbt.m.symStats[.dbt.db;`dom2]}; ([] symfile: enlist `dom2; total: enlist 4; used: enlist 3; ratio: enlist 0.75); ([name: "restricted to a sym file atom"])]
t.assertError[{.dbt.m.symStats[.dbt.db;`kt`ref]}; "ETYPE: Not a sym file: kt,ref"; ([name: "tables are not sym files"])]

// Null enumerations, enumerations nested deeper than one level, and enumerated atoms in mixed lists.
t.feature`symStatsNested
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.withDomains[`dom1`dom2`dom3!(`a`b`c;`p`q`r`s;`x`y)] {
        .Q.dd[.dbt.db;`nulls`] set ([] s: `dom1!0 1 0N 0N);
        .Q.dd[.dbt.db;`deep`] set ([] n: (enlist (`dom2$`p`q; `dom2$()); enlist enlist `dom2$enlist`r));
        .Q.dd[.dbt.db;`mixed`] set ([] x: (`dom3$`x; 1; "x"))}}]

t.assertMatch[{first each .dbt.m.symStats[.dbt.db;`dom1]`used`ratio}; (2; 2%3); ([name: "null enumerations are not used symbols"])]
t.assertMatch[{first .dbt.m.symStats[.dbt.db;`dom2]`used}; 3; ([name: "enumerations nested two levels deep"])]
t.assertMatch[{first .dbt.m.symStats[.dbt.db;`dom3]`used}; 1; ([name: "enumerated atoms in a mixed list"])]
t.assertMatch[{.dbt.m.symStats[.dbt.db]`symfile}; `dom1`dom2`dom3; ([name: "every sym file with nested enumerations is listed"])]

// Sym files of a segmented database are in the database root, the partitions are in the segments.
t.feature`symStatsSegmented
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.segs: hsym `$(1_string .dbt.db),/:("_seg1";"_seg2");
    .dbt.rmrf each .dbt.segs;
    .dbt.os.mkdir .dbt.db;
    .dbt.withDomains[(enlist[`sym]!enlist `a`b`c`d)] {
        .Q.dd[.dbt.segs 0;`2026.01.01`t`] set ([] s: `sym$`a`b);
        .Q.dd[.dbt.segs 1;`2026.01.02`t`] set ([] s: `sym$`b`d)};
    .Q.dd[.dbt.db;`par.txt] 0: 1_' string .dbt.segs}]
t.after[{.dbt.rmrf each .dbt.segs}]

t.assertMatch[{.dbt.m.symStats .dbt.db}; ([] symfile: enlist `sym; total: enlist 4; used: enlist 3; ratio: enlist 0.75); ([name: "partitions of all segments"])]


t.feature`addTab
t.before[{.dbt.init`splayed}]

t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `flatTable; ([] sym:`a`b; floatCol: 1 2f); `flat];
    get .Q.dd[.dbt.db; `flatTable]};
  ([] sym:`a`b; floatCol: 1 2f);
  ([name: "flat table"])]
t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `splayedTable; ([] sym:`x`y; realCol: 1 2e; longCol: 3 4); `splayed];
    r: select from get .Q.dd[.dbt.db; `splayedTable`];
    (type r`sym; value r`sym; r`realCol; r`longCol)};
  (20h; `x`y; 1 2e; 3 4);
  ([name: "splayed table is enumerated against sym"])]
t.assertTrue[{.dbt.noAux .dbt.db}; ([name: "staging area is removed"])]
t.assertError[{.dbt.m.addTab[.dbt.db; `splayedTable; ([] a: 1 2); `splayed]};
  "EEXIST: kdb+ object found at: ", 1_string .Q.dd[.dbt.db; `splayedTable];
  ([name: "existing splayed table is not overwritten"])]
t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `quote; ([] sym:`$(); ap:"f"$(); bp:"f"$()); `partitioned; ([domain: `sym])];
    ({`quote in key .Q.dd[.dbt.db;x]} each .dbt.dates; .dbt.m.listCols[.dbt.db;`quote])};
  (111b; `sym`ap`bp);
  ([name: "partitioned table"])]
t.assertTrue[{.dbt.noAux .dbt.db}; ([name: "staging area of partitioned table is removed"])]
t.assertTrue[{.dbt.errPrefix[{.dbt.m.addTab[.dbt.db; `quote; ([] a: 1 2); `partitioned]}; "EEXIST: kdb+ object found at: ", ", " sv 1_' string .dbt.tpaths`quote]}; ([name: "existing partitioned table is not overwritten"])]
t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `newsym; ([] s:`brandNewSym1`brandNewSym2); `splayed; ([domain: `mysym])];
    (get .Q.dd[.dbt.db;`mysym]; value get .Q.dd[.dbt.db;`newsym`s])};
  2#enlist `brandNewSym1`brandNewSym2;
  ([name: "symbols are enumerated against the given domain"])]
t.assertError[{.dbt.m.addTab[.dbt.db; `x; ([] a: 1 2)]};
  "EARGS: four or five parameters must be passed to addTab";
  ([name: "wrong number of parameters"])]

t.feature`addTabCompr
t.before[{.dbt.init`splayed}]

t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `splayedTable; ([] sym:`$(); realCol:"e"$(); longCol:"j"$()); `splayed; ([compparam: 17 2 6])];
    {-3 sublist value -21!.Q.dd[.dbt.db;`splayedTable,x]} each `sym`realCol`longCol};
  3#enlist 2 17 6i;
  ([name: "compression triple"])]
t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `splayedTable2; ([] sym:`$(); realCol:"e"$(); longCol:"j"$()); `splayed; ([compparam: ``realCol`longCol!(0 0 0; 17 2 6; 16 2 5)])];
    (-21!.Q.dd[.dbt.db;`splayedTable2`sym]; {-3 sublist value -21!.Q.dd[.dbt.db;`splayedTable2,x]} each `realCol`longCol)};
  (([]); (2 17 6i; 2 16 5i));
  ([name: "compression dictionary"])]
t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `quote; ([] sym:`a`b; ap:1 2f); `partitioned; ([compparam: 17 2 6])];
    {-3 sublist value -21!.Q.dd[.dbt.db;x,`quote`ap]} each .dbt.dates};
  3#enlist 2 17 6i;
  ([name: "compressed partitioned table"])]


// Sym files dom1 and dom2, no sym file named sym.
t.feature`addTabDomain
t.before[{.dbt.initDomains[]}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.addTab[.dbt.db; `new; ([] s:`a`b); `splayed]};
    "EDOMAIN: No sym file named sym, pass a domain or set domaincheck to 0b. Sym files found: dom1, dom2"]};
  ([name: "no domain and no sym file named sym"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addTab[.dbt.db; `new; ([] s:`a`b); `partitioned]}; "EDOMAIN: "]};
  ([name: "partitioned table, no domain and no sym file named sym"])]
t.assertMatch[{.dbt.m.addTab[.dbt.db; `nosyms; ([] a: 1 2); `splayed]; key .dbt.db};
  `2026.01.01`2026.01.02`dom1`dom2`fl`kt`nosyms`ref;
  ([name: "a table without symbol columns needs no domain"])]
t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `new; ([] s:`a`x); `splayed; ([domain: `dom1])];
    f: get .Q.dd[.dbt.db;`new`s];
    (key f; value f; get .Q.dd[.dbt.db;`dom1])};
  (`dom1; `a`x; `a`b`c`d`x);
  ([name: "a given domain is used"])]
t.assertMatch[{
    .dbt.withDomains[`dom1`kt!(`a`b`c`d; ([k: `x`y] v: 1 2))] {
        .dbt.m.addTab[.dbt.db; `fl2; ([] s: `dom1$`b`c; f: `kt$`y`x; n: (`dom1$`a`b; `dom1$())); `flat]};
    r: get .Q.dd[.dbt.db;`fl2];
    (r`s; key r`f; r`n)};
  (`b`c; `kt; (`a`b; `symbol$()));
  ([name: "flat table: enumerations become symbols, foreign keys are kept"])]
t.assertMatch[{
    .dbt.withDomains[enlist[`dom2]!enlist `s`r`q`p] {
        .Q.dd[.dbt.db;`dom2] set `p`q`r`s;
        .dbt.m.addTab[.dbt.db; `en; ([] s: `dom2$`p`s); `splayed; ([domain: `dom2])]};
    f: "j"$get .Q.dd[.dbt.db;`en`s];
    (f; get[.Q.dd[.dbt.db;`dom2]] f)};
  (0 3; `p`s);
  ([name: "data enumerated in memory is enumerated against the sym file"])]
t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `unchecked; ([] s:`a`b); `splayed; ([domaincheck: 0b])];
    (key get .Q.dd[.dbt.db;`unchecked`s]; get .Q.dd[.dbt.db;`sym])};
  (`sym; `a`b);
  ([name: "domaincheck 0b enumerates against sym"])]
t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `withsym; ([] s:`c`a); `splayed];
    (key get .Q.dd[.dbt.db;`withsym`s]; get .Q.dd[.dbt.db;`sym])};
  (`sym; `a`b`c);
  ([name: "sym is used once it exists"])]

t.feature`addTabDomainEmpty
t.before[{.dbt.rmrf .dbt.db; .dbt.os.mkdir .dbt.db}]

t.assertMatch[{
    .dbt.m.addTab[.dbt.db; `new; ([] s:`a`b); `splayed];
    (key get .Q.dd[.dbt.db;`new`s]; get .Q.dd[.dbt.db;`sym])};
  (`sym; `a`b);
  ([name: "a database without sym files gets sym"])]


t.feature`delTab
t.before[{.dbt.init`flat}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.delTab[.dbt.db; `nonExistingTab]}; "ENOTFOUND: kdb+ object not found at: ", ", " sv 1_' string .dbt.tpaths`nonExistingTab]}; ([name: "non-existing table"])]
t.assertFalse[{.dbt.m.delTab[.dbt.db; `master]; `master in key .dbt.db}; ([name: "flat table"])]
t.assertFalse[{.dbt.m.delTab[.dbt.db; `daily]; `daily in key .dbt.db}; ([name: "splayed table"])]
t.assertMatch[{.dbt.m.delTab[.dbt.db; `trade]; {`trade in key .Q.dd[.dbt.db;x]} each .dbt.dates}; 000b; ([name: "partitioned table"])]
t.assertTrue[{.dbt.noAux .dbt.db}; ([name: "trash is removed"])]

t.feature`delTabOrder
t.before[{.dbt.init`flat}]

t.assertMatch[{
    lines: .dbt.withLog {.dbt.m.delTab[.dbt.db; `trade]};
    first lines where lines like "info Removed table *"};
  "info Removed table ", 1_string .Q.dd[.dbt.db; .dbt.end,`trade];
  ([name: "most recent partition is removed first"])]


t.feature`renameTab
t.before[{.dbt.init`flat}]

t.assertError[{.dbt.m.renameTab[.dbt.db;`master;`master]};
  "ESAME: New table name must be different from old table name"; ([name: "same name"])]
t.assertTrue[{.dbt.errPrefix[{.dbt.m.renameTab[.dbt.db;`nonExistingTab;`newTab]}; "ENOTFOUND: kdb+ object not found at: ", ", " sv 1_' string .dbt.tpaths`nonExistingTab]}; ([name: "non-existing table"])]
t.assertError[{.dbt.m.renameTab[.dbt.db;`master;`exnames]};
  "EEXIST: kdb+ object exnames found at: ", 1_string .dbt.db; ([name: "target exists"])]
t.assertError[{.dbt.m.renameTab[.dbt.db;`master;`select]};
  "ENAME: Invalid name: select"; ([name: "invalid name"])]
t.assertMatch[{.dbt.m.renameTab[.dbt.db;`master;`masterRenamed]; `master`masterRenamed in key .dbt.db}; 01b; ([name: "flat table"])]
t.assertMatch[{
    d: get .Q.dd[.dbt.db;`daily`open];
    .dbt.m.renameTab[.dbt.db;`daily;`dailyRenamed];
    (`daily`dailyRenamed in key .dbt.db; d ~ get .Q.dd[.dbt.db;`dailyRenamed`open])};
  (01b; 1b); ([name: "splayed table"])]
t.assertMatch[{
    .dbt.m.renameTab[.dbt.db;`trade;`tradeRenamed];
    {`trade`tradeRenamed in key .Q.dd[.dbt.db;x]} each .dbt.dates};
  3#enlist 01b; ([name: "partitioned table"])]

t.feature`renameTabPartExisting
t.before[{.dbt.rmrf .dbt.db; .dbt.build[.dbt.db; ([tbls: `trade`quote`daily; start: .dbt.start; end: .dbt.end; mastertype: `splayed])]}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.renameTab[.dbt.db;`trade;`quote]}; "EEXIST: kdb+ object found at: ", ", " sv 1_' string .dbt.tpaths`quote]}; ([name: "target exists in partitions"])]
t.assertMatch[{{`trade`quote in key .Q.dd[.dbt.db;x]} each .dbt.dates}; 3#enlist 11b; ([name: "nothing is renamed on error"])]


t.feature`copyTab
t.before[{.dbt.init`flat}]

t.assertError[{.dbt.m.copyTab[.dbt.db;`master;`master]};
  "ESAME: Target table name must be different from source table name"; ([name: "same name"])]
t.assertTrue[{.dbt.errPrefix[{.dbt.m.copyTab[.dbt.db;`nonExistingTab;`newTab]}; "ENOTFOUND: kdb+ object not found at: ", ", " sv 1_' string .dbt.tpaths`nonExistingTab]}; ([name: "non-existing table"])]
t.assertError[{.dbt.m.copyTab[.dbt.db;`master;`exnames]};
  "EEXIST: kdb+ object exnames found at: ", 1_string .dbt.db; ([name: "target exists"])]
t.assertTrue[{.dbt.m.copyTab[.dbt.db;`master;`masterCopy]; get[.Q.dd[.dbt.db;`master]] ~ get .Q.dd[.dbt.db;`masterCopy]}; ([name: "flat table"])]
t.assertTrue[{.dbt.m.copyTab[.dbt.db;`daily;`dailyCopy]; (select from get .Q.dd[.dbt.db;`daily`]) ~ select from get .Q.dd[.dbt.db;`dailyCopy`]}; ([name: "splayed table"])]
t.assertMatch[{
    .dbt.m.copyTab[.dbt.db;`trade;`tradeCopy];
    {(select from get .Q.dd[.dbt.db;x,`trade`]) ~ select from get .Q.dd[.dbt.db;x,`tradeCopy`]} each .dbt.dates};
  111b; ([name: "partitioned table"])]
t.assertMatch[{
    p: .Q.dd[.dbt.db;.dbt.start,`trade`price];
    (p, 17 2 6) set get p;
    .dbt.m.copyTab[.dbt.db;`trade;`tradeCompr];
    q: .Q.dd[.dbt.db;.dbt.start,`tradeCompr`price];
    (-21!p) ~ -21!q};
  1b; ([name: "copyTab keeps the compression of copied columns"])]
t.assertTrue[{
    .dbt.m.copyTab[.dbt.db;`trade;`tradeBytes];
    all {read1[.Q.dd[.dbt.db;x,`trade`price]] ~ read1 .Q.dd[.dbt.db;x,`tradeBytes`price]} each .dbt.dates};
  ([name: "copied column files are identical"])]
t.assertTrue[{.dbt.noAux .dbt.db}; ([name: "staging area is removed"])]
t.assertMatch[{
    lines: .dbt.withLog {.dbt.m.copyTab[.dbt.db;`trade;`tradeCopy2]};
    last lines where lines like "info Copied *"};
  "info Copied ", (1_string .Q.dd[.dbt.db; .dbt.end,`trade]), " to ", 1_string .Q.dd[.dbt.db; .dbt.end,`tradeCopy2];
  ([name: "most recent partition is copied last"])]


t.feature`addColFlat
t.before[{.dbt.init`flat; .dbt.master: get .Q.dd[.dbt.db;`master]}]

t.assertMatch[{
    .dbt.m.addCol[.dbt.db;`master;`newCol;42];
    .dbt.m.addCol[.dbt.db;`master;`newSymCol;`mysym];
    .dbt.m.addCol[.dbt.db;`master;`newStringCol; "string"];
    get .Q.dd[.dbt.db;`master]};
  update newCol: 42, newSymCol: `mysym, newStringCol: count[i]#enlist "string" from .dbt.master;
  ([name: "atom, symbol and string columns"])]
t.assertError[{.dbt.m.addCol[.dbt.db;`master;`newCol;0]};
  "EEXIST: Column newCol already exists in master"; ([name: "existing column"])]
t.assertError[{.dbt.m.addCol[.dbt.db;`master;`newCol]};
  "EARGS: four or five parameters must be passed to addCol"; ([name: "wrong number of parameters"])]
t.assertMatch[{
    f: .Q.dd[.dbt.db;`master];
    (f;17;2;6) set get f;
    .dbt.m.addCol[.dbt.db;`master;`comprCol;0];
    -3 sublist value -21!f};
  2 17 6i; ([name: "the flat table keeps its compression"])]
t.assertMatch[{.dbt.m.addCol[.dbt.db;`master;`plainCol;0;([compparam: 0 0 0])]; -21!.Q.dd[.dbt.db;`master]};
  ([]); ([name: "a given compparam replaces the compression of the flat table"])]

t.feature`addColSplay
t.before[{.dbt.init`flat; .dbt.colNames: .dbt.m.listCols[.dbt.db;`daily]}]

t.assertError[{.dbt.m.addCol[.dbt.db;`daily;`open;0N]};
  "EEXIST: kdb+ object open found at: ", 1_string .Q.dd[.dbt.db;`daily]; ([name: "existing column"])]
t.assertError[{.dbt.m.addCol[.dbt.db;`daily;`select;0N]};
  "ENAME: Invalid name: select"; ([name: "invalid column name"])]
t.assertMatch[{
    .dbt.m.addCol[.dbt.db;`daily;`newCol;42];
    .dbt.m.addCol[.dbt.db;`daily;`newSymCol;`mysym];
    .dbt.m.addCol[.dbt.db;`daily;`newStringCol; "string"];
    (.dbt.m.listCols[.dbt.db;`daily];
     distinct get .Q.dd[.dbt.db;`daily`newCol];
     distinct value get .Q.dd[.dbt.db;`daily`newSymCol];
     distinct get .Q.dd[.dbt.db;`daily`newStringCol];
     -21!.Q.dd[.dbt.db;`daily`newCol])};
  (.dbt.colNames,`newCol`newSymCol`newStringCol; enlist 42; enlist `mysym; enlist "string"; ([]));
  ([name: "atom, symbol and string columns"])]
t.assertTrue[{.dbt.m.checkColFiles[.dbt.db;`daily]}; ([name: ".d matches the column files"])]
t.assertMatch[{
    .dbt.m.addCol[.dbt.db;`daily;`comprCol;0N; ([compparam: 17 2 6])];
    -3 sublist value -21!.Q.dd[.dbt.db;`daily`comprCol]};
  2 17 6i; ([name: "compressed column"])]

t.feature`addColPart
t.before[{.dbt.init`flat; .dbt.colNames: .dbt.m.listCols[.dbt.db;`trade]}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.addCol[.dbt.db;`trade;`size;0N]}; "EEXIST: kdb+ object size found at: ", ", " sv 1_' string .dbt.tpaths`trade]}; ([name: "existing column"])]
t.assertMatch[{
    .dbt.m.addCol[.dbt.db;`trade;`newCol;0N];
    {(get x,`.d; distinct get x,`newCol)} each .dbt.tpaths`trade};
  3#enlist (.dbt.colNames,`newCol; enlist 0N); ([name: "column with null default"])]
t.assertMatch[{
    .dbt.m.addCol[.dbt.db;`trade;`newSymCol;`symvalues;([domain:`sym])];
    {distinct value get x,`newSymCol} each .dbt.tpaths`trade};
  3#enlist enlist `symvalues; ([name: "symbol column"])]
t.assertMatch[{
    lines: .dbt.withLog {.dbt.m.addCol[.dbt.db;`trade;`orderCol;1]};
    last lines where lines like "info Added column *"};
  "info Added column orderCol to ", 1_string .Q.dd[.dbt.db; .dbt.end,`trade];
  ([name: "most recent partition is changed last"])]

// ref is enumerated against dom1, t against dom1 and dom2. No sym file named sym.
t.feature`addColDomain
t.before[{.dbt.initDomains[]}]

t.assertMatch[{
    .dbt.m.addCol[.dbt.db;`ref;`c;`zz];
    (key get .Q.dd[.dbt.db;`ref`c]; last get .Q.dd[.dbt.db;`dom1])};
  (`dom1; `zz);
  ([name: "the sym file of the table is used"])]
t.assertTrue[{.dbt.errPrefix[{.dbt.m.addCol[.dbt.db;`t;`c;`zz]};
    "EDOMAIN: Table is enumerated against several sym files: dom1, dom2. Pass a domain or set domaincheck to 0b"]};
  ([name: "table enumerated against several sym files"])]
t.assertTrue[{.dbt.errPrefix[{.dbt.m.addCol[.dbt.db;`t;`c;`zz;([domain: `sym])]};
    "EDOMAIN: Table is enumerated against dom1, dom2, not sym. Set domaincheck to 0b to use sym"]};
  ([name: "a given domain differs from that of the table"])]
t.assertMatch[{
    .dbt.m.addCol[.dbt.db;`t;`d2;`zz;([domain: `dom2])];
    {key get x,`d2} each .Q.dd[.dbt.db;] each `2026.01.01`2026.01.02,\:`t};
  `dom2`dom2;
  ([name: "a given domain of the table is used"])]
t.assertMatch[{.dbt.m.addCol[.dbt.db;`t;`num;0]; {get x,`num} each .Q.dd[.dbt.db;] each `2026.01.01`2026.01.02,\:`t};
  (0 0; 0 0);
  ([name: "a column that is not a symbol needs no domain"])]
t.assertMatch[{
    .dbt.withDomains[enlist[`dom1]!enlist `a`b`c`d] {.dbt.m.addCol[.dbt.db;`fl;`e;`dom1$`b]};
    get[.Q.dd[.dbt.db;`fl]]`e};
  `b`b;
  ([name: "an enumerated default is written as a symbol to a flat table"])]
t.assertMatch[{
    .dbt.m.addCol[.dbt.db;`t;`s0;`zz;([domain: `other; domaincheck: 0b])];
    (key get .Q.dd[.dbt.db;`2026.01.02`t`s0]; get .Q.dd[.dbt.db;`other])};
  (`other; enlist `zz);
  ([name: "domaincheck 0b uses the given domain"])]
t.assertMatch[{
    .dbt.m.addCol[.dbt.db;`t;`s1;`zz;([domaincheck: 0b])];
    key get .Q.dd[.dbt.db;`2026.01.02`t`s1]};
  `sym;
  ([name: "domaincheck 0b without a domain uses sym"])]

t.feature`addColPartFailure
// The failure is a read-only directory. A process that ignores permissions (root, for example in CI) can write
// to it anyway, so the assertions only apply if the directory is really read-only.
t.before[{
    .dbt.init`flat;
    .dbt.colNames: .dbt.m.listCols[.dbt.db;`trade];
    .dbt.chmod["555"; .Q.dd[.dbt.db;.dbt.start,`trade]];
    probe: .Q.dd[.dbt.db;.dbt.start,`trade`probe];
    .dbt.enforced: not @[{x set 1; 1b}; probe; {0b}];
    .dbt.rmrf probe}]
t.after[{.dbt.chmod["755"; .Q.dd[.dbt.db;.dbt.start,`trade]]}]

t.assertTrue[{$[.dbt.enforced; 10h~type .dbt.err {.dbt.m.addCol[.dbt.db;`trade;`newCol;0N]}; 1b]}; ([name: "write failure in an earlier partition signals an error"])]
t.assertMatch[{$[.dbt.enforced; get .Q.dd[.dbt.db;.dbt.end,`trade`.d]; .dbt.colNames]}; .dbt.colNames; ([name: "most recent partition is unchanged"])]


t.feature`delColFlat
t.before[{.dbt.init`flat}]

t.assertError[{.dbt.m.delCol[.dbt.db;`master;`nonExistingCol]};
  "ENOTFOUND: Column nonExistingCol does not exist in master"; ([name: "non-existing column"])]
t.assertMatch[{
    c: cols get .Q.dd[.dbt.db;`master];
    .dbt.m.delCol[.dbt.db;`master;`cusip];
    c except cols get .Q.dd[.dbt.db;`master]};
  enlist `cusip; ([name: "delete column"])]

t.feature`delColSplay
t.before[{.dbt.init`splayed}]

t.assertError[{.dbt.m.delCol[.dbt.db;`daily;`nonExistingCol]};
  "ENOTFOUND: kdb+ object nonExistingCol not found at: ", 1_string .Q.dd[.dbt.db;`daily]; ([name: "non-existing column"])]
t.assertMatch[{
    c: get .Q.dd[.dbt.db;`daily`.d];
    .dbt.m.delCol[.dbt.db;`daily;`open];
    (asc key[.Q.dd[.dbt.db;`daily]] except `.d; get .Q.dd[.dbt.db;`daily`.d]) ~ (asc c except `open; c except `open)};
  1b; ([name: "delete column"])]
t.assertMatch[{
    c: get .Q.dd[.dbt.db;`master`.d];
    .dbt.m.delCol[.dbt.db;`master;`description];
    (asc key[.Q.dd[.dbt.db;`master]] except `.d; get .Q.dd[.dbt.db;`master`.d]) ~ (asc c except `description; c except `description)};
  1b; ([name: "delete nested column with its # file"])]

t.feature`delColPart
t.before[{.dbt.init`flat}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.delCol[.dbt.db;`trade;`nonExistingCol]}; "ENOTFOUND: kdb+ object nonExistingCol not found at: ", ", " sv 1_' string .dbt.tpaths`trade]}; ([name: "non-existing column"])]
t.assertMatch[{
    .dbt.m.delCol[.dbt.db;`trade;`size];
    {(`size in key x; `size in get x,`.d)} each .dbt.tpaths`trade};
  3#enlist 00b; ([name: "delete column"])]
t.assertMatch[{
    lines: .dbt.withLog {.dbt.m.delCol[.dbt.db;`trade;`price]};
    lines: lines where lines like "info *";
    (first lines where lines like "info Removed price from *";
     max[where lines like "info Removed price from *"] < first where lines like "info Deleted column files *")};
  ("info Removed price from ", 1_string .Q.dd[.dbt.db; .dbt.end,`trade`.d]; 1b);
  ([name: "most recent .d is changed first, files are deleted after all .d files"])]


t.feature`renameColFlat
t.before[{.dbt.init`flat}]

t.assertError[{.dbt.m.renameCol[.dbt.db;`master;`description;`description]};
  "ESAME: New column name must be different from old column name"; ([name: "same name"])]
t.assertError[{.dbt.m.renameCol[.dbt.db;`master;`nonExistingCol;`nonExistingColCopy]};
  "ENOTFOUND: Column nonExistingCol does not exist in master"; ([name: "non-existing column"])]
t.assertError[{.dbt.m.renameCol[.dbt.db;`master;`cusip;`ex]};
  "EEXIST: Column ex exists in master"; ([name: "target exists"])]
t.assertMatch[{
    m: get .Q.dd[.dbt.db;`master];
    .dbt.m.renameCol[.dbt.db;`master;`cusip;`cusipNew];
    get[.Q.dd[.dbt.db;`master]] ~ (enlist[`cusip]!enlist `cusipNew) xcol m};
  1b; ([name: "rename column"])]

t.feature`renameColSplay
t.before[{.dbt.init`splayed}]

t.assertError[{.dbt.m.renameCol[.dbt.db;`daily;`nonExistingCol;`nonExistingColCopy]};
  "ENOTFOUND: kdb+ object nonExistingCol not found at: ", 1_string .Q.dd[.dbt.db;`daily]; ([name: "non-existing column"])]
t.assertError[{.dbt.m.renameCol[.dbt.db;`daily;`open;`close]};
  "EEXIST: Column close exists in ", 1_string .Q.dd[.dbt.db;`daily]; ([name: "target exists"])]
t.assertMatch[{
    c: get .Q.dd[.dbt.db;`daily`.d];
    d: get .Q.dd[.dbt.db;`daily`open];
    .dbt.m.renameCol[.dbt.db;`daily;`open;`openNew];
    (get[.Q.dd[.dbt.db;`daily`.d]] ~ @[c;c?`open;:;`openNew]; d ~ get .Q.dd[.dbt.db;`daily`openNew]; `open in key .Q.dd[.dbt.db;`daily])};
  110b; ([name: "rename column"])]
t.assertMatch[{
    c: get .Q.dd[.dbt.db;`master`.d];
    d: get .Q.dd[.dbt.db;`master`description];
    .dbt.m.renameCol[.dbt.db;`master;`description;`descr];
    (get[.Q.dd[.dbt.db;`master`.d]] ~ @[c;c?`description;:;`descr];
     d ~ get .Q.dd[.dbt.db;`master`descr];
     any key[.Q.dd[.dbt.db;`master]] like "description*")};
  110b; ([name: "rename nested column with its # file"])]
t.assertTrue[{.dbt.m.checkColFiles[.dbt.db;`master]}; ([name: ".d matches the column files"])]

t.feature`renameColPart
t.before[{.dbt.init`flat}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.renameCol[.dbt.db;`trade;`nonExistingCol;`nonExistingColCopy]}; "ENOTFOUND: kdb+ object nonExistingCol not found at: ", ", " sv 1_' string .dbt.tpaths`trade]}; ([name: "non-existing column"])]
t.assertError[{.dbt.m.renameCol[.dbt.db;`trade;`size;`price]};
  "EEXIST: Column price exists in ", 1_string .Q.dd[.dbt.db;.dbt.start,`trade]; ([name: "target exists"])]
t.assertMatch[{
    d: {get x,`size} each .dbt.tpaths`trade;
    .dbt.m.renameCol[.dbt.db;`trade;`size;`sizeNew];
    (d ~ {get x,`sizeNew} each .dbt.tpaths`trade;
     {(`size in key x; `size in get x,`.d; `sizeNew in get x,`.d)} each .dbt.tpaths`trade)};
  (1b; 3#enlist 001b); ([name: "rename column"])]
t.assertMatch[{
    p: .Q.dd[.dbt.db;.dbt.start,`trade`price];
    (p, 17 2 6) set get p;
    .dbt.m.renameCol[.dbt.db;`trade;`price;`priceNew];
    -3 sublist value -21!.Q.dd[.dbt.db;.dbt.start,`trade`priceNew]};
  2 17 6i; ([name: "compression is kept"])]


t.feature`copyColFlat
t.before[{.dbt.init`flat}]

t.assertError[{.dbt.m.copyCol[.dbt.db;`master;`description;`description]};
  "ESAME: Source and destination column names must be different"; ([name: "same name"])]
t.assertError[{.dbt.m.copyCol[.dbt.db;`master;`nonExistingCol;`nonExistingColCopy]};
  "ENOTFOUND: Column nonExistingCol does not exist in master"; ([name: "non-existing column"])]
t.assertError[{.dbt.m.copyCol[.dbt.db;`master;`cusip;`ex]};
  "EEXIST: Column ex exists in master"; ([name: "target exists"])]
t.assertMatch[{
    c: cols get .Q.dd[.dbt.db;`master];
    .dbt.m.copyCol[.dbt.db;`master;`cusip;`cusipCopy];
    m: get .Q.dd[.dbt.db;`master];
    (cols[m] ~ c,`cusipCopy; m[`cusip] ~ m`cusipCopy)};
  11b; ([name: "copy column"])]

t.feature`copyColSplay
t.before[{.dbt.init`splayed}]

t.assertError[{.dbt.m.copyCol[.dbt.db;`daily;`nonExistingCol;`nonExistingColCopy]};
  "ENOTFOUND: kdb+ object nonExistingCol not found at: ", 1_string .Q.dd[.dbt.db;`daily]; ([name: "non-existing column"])]
t.assertError[{.dbt.m.copyCol[.dbt.db;`daily;`open;`close]};
  "EEXIST: Column close exists in ", 1_string .Q.dd[.dbt.db;`daily]; ([name: "target exists"])]
t.assertMatch[{
    c: get .Q.dd[.dbt.db;`daily`.d];
    .dbt.m.copyCol[.dbt.db;`daily;`open;`openCopy];
    (get[.Q.dd[.dbt.db;`daily`.d]] ~ c,`openCopy; get[.Q.dd[.dbt.db;`daily`open]] ~ get .Q.dd[.dbt.db;`daily`openCopy])};
  11b; ([name: "copy column"])]
t.assertMatch[{
    c: get .Q.dd[.dbt.db;`master`.d];
    .dbt.m.copyCol[.dbt.db;`master;`description;`descriptionCopy];
    (get[.Q.dd[.dbt.db;`master`.d]] ~ c,`descriptionCopy;
     get[.Q.dd[.dbt.db;`master`description]] ~ get .Q.dd[.dbt.db;`master`descriptionCopy];
     all (`description`descriptionCopy,`$"descriptionCopy#") in key .Q.dd[.dbt.db;`master])};
  111b; ([name: "copy nested column with its # file"])]
t.assertTrue[{.dbt.m.checkColFiles[.dbt.db;`master]}; ([name: ".d matches the column files"])]

t.feature`copyColPart
t.before[{.dbt.init`flat}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.copyCol[.dbt.db;`trade;`nonExistingCol;`nonExistingColCopy]}; "ENOTFOUND: kdb+ object nonExistingCol not found at: ", ", " sv 1_' string .dbt.tpaths`trade]}; ([name: "non-existing column"])]
t.assertError[{.dbt.m.copyCol[.dbt.db;`trade;`size;`price]};
  "EEXIST: Column price exists in ", 1_string .Q.dd[.dbt.db;.dbt.start,`trade]; ([name: "target exists"])]
t.assertMatch[{
    .dbt.m.copyCol[.dbt.db;`trade;`size;`sizeCopy];
    {(last get x,`.d; get[x,`size] ~ get x,`sizeCopy)} each .dbt.tpaths`trade};
  3#enlist (`sizeCopy; 1b); ([name: "copy column"])]
t.assertMatch[{
    lines: .dbt.withLog {.dbt.m.copyCol[.dbt.db;`trade;`size;`sizeCopy2]};
    last lines where lines like "info Copied column *"};
  "info Copied column size to sizeCopy2 in ", 1_string .Q.dd[.dbt.db; .dbt.end,`trade];
  ([name: "most recent partition is changed last"])]


t.feature`reorderColsFlat
t.before[{.dbt.init`flat; .dbt.colNames: cols get .Q.dd[.dbt.db;`master]}]

t.assertError[{.dbt.m.reorderCols[.dbt.db;`master;`unknownCol]}; "ENOTFOUND: Unknown column(s): unknownCol"; ([name: "unknown column"])]
t.assertError[{.dbt.m.reorderCols[.dbt.db;`master;.dbt.colNames]}; "ESAME: New column order is the same as current order"; ([name: "same order"])]
t.assertMatch[{.dbt.m.reorderCols[.dbt.db;`master;reverse .dbt.colNames]; cols get .Q.dd[.dbt.db;`master]}; reverse .dbt.colNames; ([name: "all columns"])]
t.assertMatch[{.dbt.m.reorderCols[.dbt.db;`master;-3#.dbt.colNames]; cols get .Q.dd[.dbt.db;`master]}; (-3#.dbt.colNames),3_reverse .dbt.colNames; ([name: "some columns"])]

t.feature`reorderColsSplay
t.before[{.dbt.init`splayed; .dbt.colNames: get .Q.dd[.dbt.db;`daily`.d]}]

t.assertError[{.dbt.m.reorderCols[.dbt.db;`daily;`unknownCol]}; "ENOTFOUND: Unknown column(s): unknownCol"; ([name: "unknown column"])]
t.assertMatch[{.dbt.m.reorderCols[.dbt.db;`daily;reverse .dbt.colNames]; get .Q.dd[.dbt.db;`daily`.d]}; reverse .dbt.colNames; ([name: "all columns"])]
t.assertMatch[{.dbt.m.reorderCols[.dbt.db;`daily;last .dbt.colNames]; get .Q.dd[.dbt.db;`daily`.d]}; (last .dbt.colNames),1_reverse .dbt.colNames; ([name: "single column as symbol atom"])]

t.feature`reorderColsPart
t.before[{.dbt.init`splayed; .dbt.colNames: get .Q.dd[.dbt.db;.dbt.start,`trade`.d]}]

t.assertError[{.dbt.m.reorderCols[.dbt.db;`trade;`unknownCol]}; "ENOTFOUND: Unknown column(s): unknownCol"; ([name: "unknown column"])]
t.assertMatch[{.dbt.m.reorderCols[.dbt.db;`trade;reverse .dbt.colNames]; {get x,`.d} each .dbt.tpaths`trade}; 3#enlist reverse .dbt.colNames; ([name: "all columns"])]
t.assertMatch[{.dbt.m.reorderCols[.dbt.db;`trade;-2#.dbt.colNames]; {get x,`.d} each .dbt.tpaths`trade}; 3#enlist (-2#.dbt.colNames),2_reverse .dbt.colNames; ([name: "some columns"])]
t.assertTrue[{.dbt.m.checkDotDEquality[.dbt.db;`trade]}; ([name: ".d files are equal"])]


t.feature`fnColFlat
t.before[{.dbt.init`flat; .dbt.master: get .Q.dd[.dbt.db;`master]}]

t.assertError[{.dbt.m.fnCol[.dbt.db;`master;`nonExistingCol;10*]}; "ENOTFOUND: Column nonExistingCol does not exist in master"; ([name: "non-existing column"])]
t.assertMatch[{
    .dbt.m.fnCol[.dbt.db;`master;`issueprice;10*];
    .dbt.m.fnCol[.dbt.db;`master;`description;upper];
    get .Q.dd[.dbt.db;`master]};
  update issueprice: 10*issueprice, description: upper description from .dbt.master; ([name: "numeric and nested columns"])]

t.feature`fnColSplay
t.before[{.dbt.init`flat}]

t.assertError[{.dbt.m.fnCol[.dbt.db;`daily;`nonExistingCol;10*]};
  "ENOTFOUND: kdb+ object nonExistingCol not found at: ", 1_string .Q.dd[.dbt.db;`daily]; ([name: "non-existing column"])]
t.assertTrue[{o: get .Q.dd[.dbt.db;`daily`open]; .dbt.m.fnCol[.dbt.db;`daily;`open;10*]; (10*o) ~ get .Q.dd[.dbt.db;`daily`open]}; ([name: "apply function"])]
t.assertMatch[{
    p: .Q.dd[.dbt.db;`daily`close];
    (p, 17 2 6) set get p;
    .dbt.m.fnCol[.dbt.db;`daily;`close;2*];
    -3 sublist value -21!p};
  2 17 6i; ([name: "compression is kept"])]

t.feature`fnColPart
t.before[{.dbt.init`flat; .dbt.size: {get x,`size} each .dbt.tpaths`trade}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.fnCol[.dbt.db;`trade;`nonExistingCol;10*]}; "ENOTFOUND: kdb+ object nonExistingCol not found at: ", ", " sv 1_' string .dbt.tpaths`trade]}; ([name: "non-existing column"])]
t.assertMatch[{.dbt.m.fnCol[.dbt.db;`trade;`size;10*]; {get x,`size} each .dbt.tpaths`trade}; 10*.dbt.size; ([name: "all partitions"])]
t.assertMatch[{.dbt.m.fnCol[.dbt.db;`trade;`size;neg;.dbt.start]; {get x,`size} each .dbt.tpaths`trade}; (-1 1 1)*10*.dbt.size; ([name: "single date"])]
t.assertMatch[{.dbt.m.fnCol[.dbt.db;`trade;`size;neg;.dbt.start,.dbt.end]; {get x,`size} each .dbt.tpaths`trade}; (1 1 -1)*10*.dbt.size; ([name: "list of dates"])]


t.feature`castColFlat
t.before[{.dbt.init`flat; .dbt.master: get .Q.dd[.dbt.db;`master]}]

t.assertError[{.dbt.m.castCol[.dbt.db;`master;`nonExistingCol;"f"]}; "ENOTFOUND: Column nonExistingCol does not exist in master"; ([name: "non-existing column"])]
t.assertMatch[{.dbt.m.castCol[.dbt.db;`master;`issueprice;"e"]; get[.Q.dd[.dbt.db;`master]]`issueprice}; "e"$.dbt.master`issueprice; ([name: "cast to real"])]
t.assertMatch[{.dbt.m.castCol[.dbt.db;`master;`cusip;"string"]; get[.Q.dd[.dbt.db;`master]]`cusip}; string .dbt.master`cusip; ([name: "cast to string"])]

t.feature`castColSplay
t.before[{.dbt.init`flat}]

t.assertError[{.dbt.m.castCol[.dbt.db;`daily;`nonExistingCol;"f"]};
  "ENOTFOUND: kdb+ object nonExistingCol not found at: ", 1_string .Q.dd[.dbt.db;`daily]; ([name: "non-existing column"])]
t.assertTrue[{o: get .Q.dd[.dbt.db;`daily`open]; .dbt.m.castCol[.dbt.db;`daily;`open;"e"]; ("e"$o) ~ get .Q.dd[.dbt.db;`daily`open]}; ([name: "cast to real"])]
t.assertTrue[{o: get .Q.dd[.dbt.db;`daily`close]; .dbt.m.castCol[.dbt.db;`daily;`close;`real]; ("e"$o) ~ get .Q.dd[.dbt.db;`daily`close]}; ([name: "cast with type name"])]

t.feature`castColPart
t.before[{.dbt.init`flat; .dbt.size: {get x,`size} each .dbt.tpaths`trade}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.castCol[.dbt.db;`trade;`nonExistingCol;"f"]}; "ENOTFOUND: kdb+ object nonExistingCol not found at: ", ", " sv 1_' string .dbt.tpaths`trade]}; ([name: "non-existing column"])]
t.assertMatch[{.dbt.m.castCol[.dbt.db;`trade;`size;"e";.dbt.start,.dbt.end]; {type get x,`size} each .dbt.tpaths`trade}; 8 7 8h; ([name: "list of dates"])]
t.assertMatch[{.dbt.m.castCol[.dbt.db;`trade;`size;"e"]; {get x,`size} each .dbt.tpaths`trade}; "e"$.dbt.size; ([name: "all partitions"])]


t.feature`attrFlat
t.before[{.dbt.init`flat}]

t.assertError[{.dbt.m.setAttr[.dbt.db;`master;`nonExistingCol;`s]}; "ENOTFOUND: Column nonExistingCol does not exist in master"; ([name: "non-existing column"])]
t.assertMatch[{.dbt.m.setAttr[.dbt.db;`master;`cusip;`g]; attr get[.Q.dd[.dbt.db;`master]]`cusip}; `g; ([name: "set attribute"])]
t.assertMatch[{.dbt.m.rmAttr[.dbt.db;`master;`cusip]; attr get[.Q.dd[.dbt.db;`master]]`cusip}; `; ([name: "remove attribute"])]

t.feature`attrSplay
t.before[{.dbt.init`flat}]

t.assertError[{.dbt.m.setAttr[.dbt.db;`daily;`nonExistingCol;`s]};
  "ENOTFOUND: kdb+ object nonExistingCol not found at: ", 1_string .Q.dd[.dbt.db;`daily]; ([name: "non-existing column"])]
t.assertMatch[{.dbt.m.setAttr[.dbt.db;`daily;`open;`g]; attr get .Q.dd[.dbt.db;`daily`open]}; `g; ([name: "set attribute"])]
t.assertMatch[{.dbt.m.rmAttr[.dbt.db;`daily;`open]; attr get .Q.dd[.dbt.db;`daily`open]}; `; ([name: "remove attribute"])]
t.assertError[{.dbt.m.rmAttr[.dbt.db;`daily]}; "EARGS: three or four parameters must be passed to rmAttr"; ([name: "wrong number of parameters"])]

t.feature`attrPart
t.before[{.dbt.init`flat}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.setAttr[.dbt.db;`trade;`nonExistingCol;`s]}; "ENOTFOUND: kdb+ object nonExistingCol not found at: ", ", " sv 1_' string .dbt.tpaths`trade]}; ([name: "non-existing column"])]
t.assertMatch[{.dbt.m.setAttr[.dbt.db;`trade;`size;`g]; {attr get x,`size} each .dbt.tpaths`trade}; `g`g`g; ([name: "set attribute"])]
t.assertMatch[{.dbt.m.rmAttr[.dbt.db;`trade;`size;.dbt.start,.dbt.end]; {attr get x,`size} each .dbt.tpaths`trade}; ``g`; ([name: "remove attribute for a list of dates"])]
t.assertMatch[{.dbt.m.rmAttr[.dbt.db;`trade;`size]; {attr get x,`size} each .dbt.tpaths`trade}; ```; ([name: "remove attribute"])]
t.assertMatch[{.dbt.m.setAttr[.dbt.db;`trade;`size;`g;.dbt.end]; {attr get x,`size} each .dbt.tpaths`trade}; ```g; ([name: "set attribute for a single date"])]
t.assertMatch[{.dbt.m.setAttr[.dbt.db;`trade;`size;`g;.dbt.start,.dbt.end]; {attr get x,`size} each .dbt.tpaths`trade}; `g``g; ([name: "set attribute for a list of dates"])]


t.feature`addMissingCols
t.before[{
    .dbt.init`flat;
    .dbt.colNames: get .Q.dd[.dbt.db;.dbt.start,`trade`.d];
    .dbt.good: hsym `$(1_string .Q.dd[.dbt.db;.dbt.start,`trade]),"Copy";
    .dbt.copy[.Q.dd[.dbt.db;.dbt.start,`trade]; .dbt.good];
    (.Q.dd[.dbt.good;`price], 17 2 5) set get .Q.dd[.dbt.good;`price]}]

t.assertError[{.dbt.m.addMissingCols[.dbt.db;`daily;.dbt.good]}; "ETABLETYPE: addMissingCols is only applicable to partitioned tables"; ([name: "not a partitioned table"])]
t.assertMatch[{
    .dbt.m.delCol[.dbt.db;`trade;`size];
    .dbt.m.addMissingCols[.dbt.db;`trade;.dbt.good];
    .dbt.m.listCols[.dbt.db;`trade]};
  .dbt.colNames; ([name: "single missing column"])]
t.assertMatch[{
    .dbt.m.delCol[.dbt.db;`trade;] each `size`price`stop;
    .dbt.m.addMissingCols[.dbt.db;`trade;.dbt.good];
    {get x,`.d} each .dbt.tpaths`trade};
  3#enlist .dbt.colNames; ([name: "multiple missing columns"])]
t.assertMatch[{{distinct get x,`size} each .dbt.tpaths`trade}; 3#enlist enlist 0N; ([name: "missing column is filled with typed nulls"])]
t.assertMatch[{{-3 sublist value -21!.Q.dd[x;`price]} each .dbt.tpaths`trade}; 3#enlist 2 17 5i; ([name: "compression of the good column is used"])]
t.assertTrue[{all .dbt.m.checkColFiles[.dbt.db;`trade]}; ([name: ".d matches the column files"])]
t.assertMatch[{
    .Q.dd[.dbt.good;`.d] set get[.Q.dd[.dbt.good;`.d]],`note;
    .Q.dd[.dbt.good;`note] set count[get .Q.dd[.dbt.good;`size]]#enlist "abc";
    .dbt.m.addMissingCols[.dbt.db;`trade;.dbt.good];
    {distinct get x,`note} each .dbt.tpaths`trade};
  3#enlist enlist ""; ([name: "missing nested column is filled with empty items"])]


t.feature`returnValues
t.before[{.dbt.init`flat}]

t.assertMatch[{.dbt.m.addTab[.dbt.db; `quote; ([] ap: 1 2f); `partitioned]}; .dbt.tpaths`quote; ([name: "addTab returns the new table directories"])]
t.assertMatch[{.dbt.m.addTab[.dbt.db; `ref; ([] a: 1 2); `flat]}; enlist .Q.dd[.dbt.db;`ref]; ([name: "addTab returns the flat table file"])]
t.assertMatch[{.dbt.m.addCol[.dbt.db; `trade; `newCol; 0]}; .dbt.tpaths`trade; ([name: "addCol returns the table directories"])]
t.assertMatch[{.dbt.m.addCol[.dbt.db; `master; `newCol; 0]}; enlist .Q.dd[.dbt.db;`master]; ([name: "addCol on a flat table returns the file"])]
t.assertMatch[{.dbt.m.renameCol[.dbt.db; `trade; `newCol; `newCol2]}; .dbt.tpaths`trade; ([name: "renameCol returns the table directories"])]
t.assertMatch[{.dbt.m.copyCol[.dbt.db; `daily; `open; `open2]}; enlist .Q.dd[.dbt.db;`daily]; ([name: "copyCol on a splayed table returns its directory"])]
t.assertMatch[{.dbt.m.delCol[.dbt.db; `trade; `newCol2]}; .dbt.tpaths`trade; ([name: "delCol returns the table directories"])]
t.assertMatch[{.dbt.m.reorderCols[.dbt.db; `trade; `price]}; .dbt.tpaths`trade; ([name: "reorderCols returns the table directories"])]
t.assertMatch[{.dbt.m.setAttr[.dbt.db; `trade; `size; `g; .dbt.end]}; enlist .dbt.tpaths[`trade] 2; ([name: "setAttr for one date returns one directory"])]
t.assertMatch[{.dbt.m.setAttr[.dbt.db; `trade; `size; `g]}; 2#.dbt.tpaths`trade; ([name: "setAttr leaves out partitions that already have the attribute"])]
t.assertMatch[{.dbt.m.setAttr[.dbt.db; `trade; `size; `g]}; `symbol$(); ([name: "setAttr returns an empty list if nothing changed"])]
t.assertMatch[{.dbt.m.renameTab[.dbt.db; `quote; `quote2]}; .dbt.tpaths`quote2; ([name: "renameTab returns the new table directories"])]
t.assertMatch[{.dbt.m.copyTab[.dbt.db; `daily; `daily2]}; enlist .Q.dd[.dbt.db;`daily2]; ([name: "copyTab returns the copy"])]
t.assertMatch[{.dbt.m.delTab[.dbt.db; `quote2]}; .dbt.tpaths`quote2; ([name: "delTab returns the deleted table directories"])]
t.assertMatch[{
    g: hsym `$(1_string .Q.dd[.dbt.db;.dbt.start,`trade]),"Copy";
    .dbt.copy[.Q.dd[.dbt.db;.dbt.start,`trade]; g];
    .dbt.rmrf .Q.dd[.dbt.db;.dbt.end,`trade`price];
    .Q.dd[.dbt.db;.dbt.end,`trade`.d] set get[.Q.dd[.dbt.db;.dbt.end,`trade`.d]] except `price;
    .dbt.m.addMissingCols[.dbt.db; `trade; g]};
  enlist .Q.dd[.dbt.db;.dbt.end,`trade]; ([name: "addMissingCols returns only the directories it changed"])]
t.assertTrue[{
    lines: .dbt.withLog {.dbt.m.addCol[.dbt.db;`trade;`c3;0]};
    last[lines] like "info addCol completed in *, changed 3 table(s)"};
  ([name: "number of changed tables is logged"])]


// Segmented database: par.txt lists two segments, the most recent partition is in the first segment.
t.feature`segmented
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.segs: hsym `$(1_string .dbt.db),/:("_seg1";"_seg2");
    .dbt.rmrf each .dbt.segs;
    .dbt.spaths: .Q.dd'[.dbt.segs 0 1 0; (2026.01.01 2026.01.02 2026.01.03),\:`t];
    {.Q.dd[x;`] set ([] a: 1 2 3; b: 4 5 6f)} each .dbt.spaths;
    .dbt.os.mkdir .dbt.db;
    .Q.dd[.dbt.db;`par.txt] 0: 1_' string .dbt.segs}]
t.after[{.dbt.rmrf each .dbt.segs}]

t.assertMatch[{
    lines: .dbt.withLog {.dbt.m.addCol[.dbt.db;`t;`c;0]};
    ({get x,`.d} each .dbt.spaths; last lines where lines like "info Added column *")};
  (3#enlist `a`b`c; "info Added column c to ", 1_string last .dbt.spaths);
  ([name: "addCol changes the most recent partition last"])]
t.assertMatch[{
    .dbt.m.renameCol[.dbt.db;`t;`c;`d];
    {get x,`.d} each .dbt.spaths};
  3#enlist `a`b`d; ([name: "renameCol across segments"])]
t.assertMatch[{.dbt.m.addCol[.dbt.db;`t;`e;0]}; .dbt.spaths; ([name: "result is in partition order across segments"])]
t.assertMatch[{
    .dbt.m.copyTab[.dbt.db;`t;`u];
    ({`u in key first ` vs x} each .dbt.spaths; .dbt.noAux each .dbt.segs)};
  (111b; 11b); ([name: "copyTab across segments removes the staging areas"])]
t.assertMatch[{
    lines: .dbt.withLog {.dbt.m.delTab[.dbt.db;`u]};
    ({`u in key first ` vs x} each .dbt.spaths; .dbt.noAux each .dbt.segs; first lines where lines like "info Removed table *")};
  (000b; 11b; "info Removed table ", 1_string .Q.dd[first ` vs last .dbt.spaths;`u]);
  ([name: "delTab across segments removes the most recent partition first"])]


// Integer partitions are ordered numerically: 10 is the most recent.
t.feature`intPartitions
t.before[{
    .dbt.rmrf .dbt.db;
    {.Q.dd[.dbt.db;x,`t`] set ([] a: 1 2)} each `1`2`10}]

t.assertMatch[{
    lines: .dbt.withLog {.dbt.m.addCol[.dbt.db;`t;`c;0]};
    last lines where lines like "info Added column *"};
  "info Added column c to ", 1_string .Q.dd[.dbt.db;`10`t];
  ([name: "most recent integer partition is changed last"])]


// addTab does not overwrite an existing flat table.
t.feature`addTabFlatExists
t.before[{
    .dbt.rmrf .dbt.db;
    .Q.dd[.dbt.db;`t] set ([] a: 1 2)}]

t.assertTrue[{.dbt.errStarts[{.dbt.m.addTab[.dbt.db;`t;([] a: 3 4 5);`flat]}; "EEXIST: "]}; ([name: "addTab fails if the flat table exists"])]
t.assertMatch[{get .Q.dd[.dbt.db;`t]}; ([] a: 1 2); ([name: "the existing flat table is unchanged"])]


// fnCol and castCol check the shape of the result before writing it.
t.feature`fnColShape
t.before[{
    .dbt.rmrf .dbt.db;
    .Q.dd[.dbt.db;`flat] set ([] a: 1 2; b: 3 4);
    .Q.dd[.dbt.db;`s`] set ([] a: 1 2; b: 3 4);
    {.Q.dd[.dbt.db;x,`p`] set ([] a: 1 2; b: 3 4)} each `2026.01.01`2026.01.02}]

t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`s;`a;1#]}; "ELENGTH: "]}; ([name: "fnCol fails if the result has a different count (splayed)"])]
t.assertMatch[{(get .Q.dd[.dbt.db;`s`a]; count select from get .Q.dd[.dbt.db;`s`])}; (1 2; 2); ([name: "the splayed column is unchanged"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`s;`a;first]}; "ELENGTH: "]}; ([name: "fnCol fails if the result is an atom"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`flat;`a;1#]}; "ELENGTH: "]}; ([name: "fnCol fails if the result has a different count (flat)"])]
t.assertMatch[{get .Q.dd[.dbt.db;`flat]}; ([] a: 1 2; b: 3 4); ([name: "the flat table is unchanged"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`p;`a;1#]}; "ELENGTH: "]}; ([name: "fnCol fails if the result has a different count (partitioned)"])]
t.assertMatch[{get each .Q.dd[.dbt.db;] each (`2026.01.01`p`a;`2026.01.02`p`a)}; (1 2;1 2); ([name: "the partitioned columns are unchanged"])]
t.assertMatch[{.dbt.m.fnCol[.dbt.db;`s;`a;reverse]; get .Q.dd[.dbt.db;`s`a]}; 2 1; ([name: "fnCol accepts a result of the same count"])]


// par.txt entries that are not absolute are relative to the database root, not to the working directory.
t.feature`segmentedRelative
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.segs: hsym `$(1_string .dbt.db),/:("_seg1";"_seg2");
    .dbt.rmrf each .dbt.segs;
    .dbt.spaths: .Q.dd'[.dbt.segs 0 1; 2026.01.01 2026.01.02,\:`t];
    {.Q.dd[x;`] set ([] a: 1 2 3)} each .dbt.spaths;
    .dbt.os.mkdir .dbt.db;
    .Q.dd[.dbt.db;`par.txt] 0: {"../",string last ` vs x} each .dbt.segs}]
t.after[{.dbt.rmrf each .dbt.segs}]

t.assertTrue[{.dbt.m.checkTabExistence[.dbt.db;`t]}; ([name: "relative par.txt entries are found from any working directory"])]
t.assertMatch[{count .dbt.m.addCol[.dbt.db;`t;`c;0]}; 2; ([name: "relative par.txt entries are changed"])]
t.assertMatch[{get each .Q.dd[;`.d] each .dbt.spaths}; 2#enlist `a`c; ([name: "both segments have the new column"])]


// A database without partitions is an error, not an empty result.
t.feature`noPartitions
t.before[{.dbt.rmrf .dbt.db; .dbt.os.mkdir .dbt.db}]

t.assertTrue[{.dbt.errStarts[{.dbt.m.checkTabExistence[.dbt.db;`t]}; "ENOTFOUND: "]}; ([name: "checkTabExistence fails if no partition is found"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addCol[.dbt.db;`t;`c;0]}; "ENOTFOUND: "]}; ([name: "addCol fails if no partition is found"])]


// delCol does not remove the only column of a table.
t.feature`delColLast
t.before[{
    .dbt.rmrf .dbt.db;
    .Q.dd[.dbt.db;`flat] set ([] a: 1 2);
    .Q.dd[.dbt.db;`s`] set ([] a: 1 2);
    .Q.dd[.dbt.db;`2026.01.01`p`] set ([] a: 1 2);
    .Q.dd[.dbt.db;`2026.01.02`p`] set ([] a: 1 2; b: 3 4)}]

t.assertTrue[{.dbt.errStarts[{.dbt.m.delCol[.dbt.db;`flat;`a]}; "ELASTCOL: "]}; ([name: "delCol fails on the only column of a flat table"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.delCol[.dbt.db;`s;`a]}; "ELASTCOL: "]}; ([name: "delCol fails on the only column of a splayed table"])]
t.assertMatch[{(get .Q.dd[.dbt.db;`s`.d]; get .Q.dd[.dbt.db;`s`a])}; (enlist `a; 1 2); ([name: "the splayed table is unchanged"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.delCol[.dbt.db;`p;`a]}; "ELASTCOL: "]}; ([name: "delCol fails if any partition would be left without columns"])]
t.assertMatch[{get each .Q.dd[.dbt.db;] each (`2026.01.01`p`.d;`2026.01.02`p`.d)}; (enlist `a; `a`b); ([name: "no partition is changed"])]


// listCols uses the same partition discovery as the mutators.
t.feature`listColsDiscovery
t.before[{
    .dbt.rmrf .dbt.db;
    {.Q.dd[.dbt.db;x,`t`] set ([] a: 1 2; b: 3 4)} each `2`3;
    .Q.dd[.dbt.db;`10`t`] set ([] a: 1 2; c: 3 4)}]

t.assertMatch[{.dbt.m.listCols[.dbt.db;`t]}; `a`c; ([name: "listCols reads the most recent integer partition"])]


// A date selector is for partitioned tables only.
t.feature`dateSelector
t.before[{
    .dbt.rmrf .dbt.db;
    .Q.dd[.dbt.db;`flat] set ([] a: 1 2);
    .Q.dd[.dbt.db;`s`] set ([] a: 1 2);
    {.Q.dd[.dbt.db;x,`p`] set ([] a: 1 2)} each `2026.01.01`2026.01.02}]

t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`s;`a;neg;2026.01.01]}; "ETABLETYPE: "]}; ([name: "fnCol rejects a date selector on a splayed table"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.castCol[.dbt.db;`flat;`a;`float;2026.01.01]}; "ETABLETYPE: "]}; ([name: "castCol rejects a date selector on a flat table"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.rmAttr[.dbt.db;`s;`a;2026.01.01]}; "ETABLETYPE: "]}; ([name: "rmAttr rejects a date selector on a splayed table"])]
t.assertMatch[{get .Q.dd[.dbt.db;`s`a]}; 1 2; ([name: "the splayed column is unchanged"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`p;`a;neg;2026.02.01]}; "ENOTFOUND: "]}; ([name: "a date selector that matches no partition fails"])]
t.assertMatch[{.dbt.m.fnCol[.dbt.db;`p;`a;neg;2026.01.02]; get each .Q.dd[.dbt.db;] each (`2026.01.01`p`a;`2026.01.02`p`a)}; (1 2;-1 -2); ([name: "a date selector restricts a partitioned table"])]


// plan reports the paths and conflicts of an operation without changing anything.
t.feature`plan
t.before[{
    .dbt.rmrf .dbt.db;
    {.Q.dd[.dbt.db;x,`t`] set ([] a: 1 2; b: 3 4)} each `2026.01.01`2026.01.02`2026.01.03;
    .Q.dd[.dbt.db;`flat] set ([] a: 1 2)}]

t.assertMatch[{select step, status from .dbt.m.plan[`addCol; (.dbt.db;`t;`c;0)]}; ([] step: 1 2 3; status: `ok`ok`ok); ([name: "addCol plan lists partitions, the most recent last"])]
t.assertMatch[{.dbt.m.plan[`delCol; (.dbt.db;`t;`a)]`path}; reverse .Q.dd[.dbt.db;] each (`2026.01.01`t;`2026.01.02`t;`2026.01.03`t); ([name: "delCol plan lists the most recent partition first"])]
t.assertMatch[{.dbt.m.plan[`renameCol; (.dbt.db;`t;`a;`b)]`status}; 3#`conflict; ([name: "renameCol plan reports an existing target column"])]
t.assertTrue[{all .dbt.m.plan[`renameCol; (.dbt.db;`t;`a;`b)][`detail] like "EEXIST: *"}; ([name: "the detail is the error the operation would signal"])]
t.assertMatch[{.dbt.m.plan[`renameTab; (.dbt.db;`t;`u)]`status}; 3#`ok; ([name: "renameTab plan"])]
t.assertMatch[{.dbt.m.plan[`renameTab; (.dbt.db;`t;`1u)]`status}; enlist `conflict; ([name: "renameTab plan reports an invalid name"])]
t.assertMatch[{.dbt.m.plan[`delCol; (.dbt.db;`flat;`a)]`detail}; enlist "ELASTCOL: Cannot delete the only column a of ", 1_string .Q.dd[.dbt.db;`flat]; ([name: "delCol plan reports the last column"])]
t.assertMatch[{.dbt.m.plan[`fnCol; (.dbt.db;`t;`a;neg;2026.01.02)]`path}; enlist .Q.dd[.dbt.db;`2026.01.02`t]; ([name: "fnCol plan restricts to the dates"])]
t.assertTrue[{all .dbt.m.plan[`fnCol; (.dbt.db;`flat;`a;neg;2026.01.02)][`detail] like "ETABLETYPE: *"}; ([name: "fnCol plan reports a date selector on a flat table"])]
t.assertTrue[{all .dbt.m.plan[`addCol; (.dbt.db;`nope;`c;0)][`detail] like "ENOTFOUND: *"}; ([name: "addCol plan reports a missing table"])]
t.assertTrue[{all .dbt.m.plan[`addTab; (.dbt.db;`flat;();`flat)][`detail] like "EEXIST: *"}; ([name: "addTab plan reports an existing table"])]
t.assertMatch[{.dbt.m.plan[`addTab; (.dbt.db;`new;();`partitioned)]`status}; 3#`ok; ([name: "addTab plan lists the partitions of a new table"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.plan[`nosuch; (.dbt.db;`t)]}; "EARGS: "]}; ([name: "plan rejects an unknown operation"])]
t.assertMatch[{
    .dbt.rmrf .dbt.db2: hsym `$(1_string .dbt.db),"_empty";
    .dbt.os.mkdir .dbt.db2;
    r: .dbt.m.plan[`addCol; (.dbt.db2;`t;`c;0)];
    .dbt.rmrf .dbt.db2;
    (r`status; all r[`detail] like "ENOTFOUND: No partitions*")};
  (enlist `conflict; 1b); ([name: "plan reports a database without partitions"])]
t.assertMatch[{
    .dbt.m.plan[`addCol; (.dbt.db;`t;`c;0)]; .dbt.m.plan[`delTab; (.dbt.db;`t)];
    ({get x,`.d} each .Q.dd[.dbt.db;] each (`2026.01.01`t;`2026.01.02`t;`2026.01.03`t); (`#) key .dbt.db)};
  (3#enlist `a`b; `2026.01.01`2026.01.02`2026.01.03`flat);
  ([name: "plan does not change the database"])]

// plan chooses the sym file with the same checks as addTab and addCol.
t.feature`planDomain
t.before[{.dbt.initDomains[]}]

t.assertMatch[{r: .dbt.m.plan[`addTab; (.dbt.db;`new;([] s:`a`b);`splayed)]; (r`status; all r[`detail] like "EDOMAIN: *")};
  (enlist `conflict; 1b); ([name: "addTab plan reports a missing domain"])]
t.assertMatch[{.dbt.m.plan[`addTab; (.dbt.db;`new;([] s:`a`b);`partitioned;([domain: `dom2]))]`detail};
  2#enlist "enumerates symbols against dom2"; ([name: "addTab plan names the given domain"])]
t.assertMatch[{.dbt.m.plan[`addTab; (.dbt.db;`new;([] s:`a`b);`flat)]`detail};
  enlist ""; ([name: "addTab plan of a flat table enumerates nothing"])]
t.assertMatch[{.dbt.m.plan[`addCol; (.dbt.db;`ref;`c;`zz)]`detail};
  enlist "enumerates symbols against dom1"; ([name: "addCol plan names the sym file of the table"])]
t.assertMatch[{r: .dbt.m.plan[`addCol; (.dbt.db;`t;`c;`zz)]; (r`status; all r[`detail] like "EDOMAIN: *")};
  (enlist `conflict; 1b); ([name: "addCol plan reports several sym files"])]
t.assertMatch[{.dbt.m.plan[`addCol; (.dbt.db;`ref;`c;0)]`detail};
  enlist ""; ([name: "addCol plan of a column that is not a symbol"])]
t.assertMatch[{.dbt.m.plan[`addCol; (.dbt.db;`t;`s;`zz;([domain: `dom1]))]`status};
  `conflict`conflict; ([name: "addCol plan still reports an existing column"])]


// fnCol writes only a list with the count of the column, and evaluates the function once.
// fnCol enumerates symbols in the result against the sym file of the column.
// t is enumerated against dom1 and dom2, u only against dom1. The functions resolve the enumerations with value,
// so dom1 is defined while they run. With secondary threads, new symbols are added on the main thread.
t.feature`fnColEnum
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.withDomains[`dom1`dom2!(`a`b`c;`p`q)] {
        {.Q.dd[.dbt.db;x,`t`] set ([] s: `p#`dom1$`a`a`b; c: ("ab";"cd";"ab"); n: (`dom1$`a`b; `dom1$enlist`c; `dom1$()); o: `dom2$`p`q`p)} each `2026.01.01`2026.01.02;
        {.Q.dd[.dbt.db;x,`u`] set ([] s: `dom1$`a`b; c: ("xx";"yy"))} each `2026.01.01`2026.01.02}}]
.dbt.dom1:{[f] .dbt.withDomains[enlist[`dom1]!enlist get .Q.dd[.dbt.db;`dom1]] f};
.dbt.symCol:{[p;c] f: get .Q.dd[.dbt.db;p,c]; (key f; get[.Q.dd[.dbt.db;key f]] "j"$f; attr f)};

t.assertMatch[{
    .dbt.dom1 {.dbt.m.fnCol[.dbt.db;`t;`s;{`p#upper value x}]};
    (.dbt.symCol[`2026.01.02`t;`s]; get .Q.dd[.dbt.db;`dom1])};
  ((`dom1; `A`A`B; `p); `a`b`c`A`B);
  ([name: "new symbols are added to the sym file of the column"])]
t.assertMatch[{
    .dbt.dom1 {.dbt.m.fnCol[.dbt.db;`t;`s;{`p#lower value x}]};
    (.dbt.symCol[`2026.01.01`t;`s]; get .Q.dd[.dbt.db;`dom1])};
  ((`dom1; `a`a`b; `p); `a`b`c`A`B);
  ([name: "symbols of the sym file are enumerated in every partition"])]
t.assertMatch[{.dbt.dom1 {.dbt.m.fnCol[.dbt.db;`t;`s;value]}}; `symbol$();
  ([name: "a result with the same symbols does not change the column"])]
t.assertMatch[{
    .dbt.dom1 {.dbt.m.fnCol[.dbt.db;`t;`n;{reverse each value each x}]};
    f: get .Q.dd[.dbt.db;`2026.01.01`t`n];
    (key first f; get[.Q.dd[.dbt.db;`dom1]] "j"$f)};
  (`dom1; (`b`a; enlist `c; `symbol$()));
  ([name: "nested column"])]
t.assertTrue[{.dbt.errPrefix[{.dbt.m.castCol[.dbt.db;`t;`c;`]};
    "EDOMAIN: Table is enumerated against several sym files: dom1, dom2. Pass a domain or set domaincheck to 0b"]};
  ([name: "a column that is not enumerated, in a table enumerated against several sym files"])]
t.assertMatch[{.dbt.m.castCol[.dbt.db;`u;`c;`]; .dbt.symCol[`2026.01.02`u;`c]};
  (`dom1; `xx`yy; `);
  ([name: "a column that is not enumerated gets the sym file of the table"])]
t.assertMatch[{
    p: .Q.dd[.dbt.db;`2026.01.01`u`s];
    (p;17;2;6) set get p;
    .dbt.m.setAttr[.dbt.db;`u;`s;`g];
    (attr get p; -3 sublist value -21!p)};
  (`g; 2 17 6i);
  ([name: "the rewritten column keeps its compression"])]
t.assertMatch[{
    .dbt.dom1 {.dbt.m.fnCol[.dbt.db;`t;`n;{count each x}]};
    (get .Q.dd[.dbt.db;`2026.01.01`t`n]; .dbt.m.checkColFiles[.dbt.db;`t])};
  (2 1 0; 1b);
  ([name: "the # files of a nested column that became simple are deleted"])]
t.assertTrue[{.dbt.noAux .dbt.db}; ([name: "staging area is removed"])]

// Each partition keeps the sym file its column is enumerated against: 2026.01.01 dom1, 2026.01.02 dom2.
t.feature`fnColEnumPerPartition
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.withDomains[`dom1`dom2!(`a`b;`a`b)] {
        .Q.dd[.dbt.db;`2026.01.01`t`] set ([] s: `dom1$`a`b);
        .Q.dd[.dbt.db;`2026.01.02`t`] set ([] s: `dom2$`a`b)}}]
.dbt.doms:{[f] .dbt.withDomains[`dom1`dom2!get each .Q.dd[.dbt.db;] each `dom1`dom2] f};
.dbt.partDoms:{{key get x,`t`s} each .Q.dd[.dbt.db;] each `2026.01.01`2026.01.02};

t.assertMatch[{(.dbt.doms {.dbt.m.fnCol[.dbt.db;`t;`s;value]}; .dbt.partDoms[])}; (`symbol$(); `dom1`dom2);
  ([name: "a result with the same symbols does not move a partition to another sym file"])]
// peach threads cannot update globals, so each call writes a file
t.assertMatch[{
    .dbt.rmrf d: hsym `$(1_string .dbt.db),"_calls";
    .dbt.doms {[d;y] .dbt.m.fnCol[.dbt.db;`t;`s;{[d;x] .Q.dd[d;`$string rand 0Ng] set 1; value x}[d]]}[d];
    n: count key d;
    .dbt.rmrf d;
    n};
  2; ([name: "the function is called once per partition if the sym files of all partitions have its symbols"])]
t.assertMatch[{
    .dbt.doms {.dbt.m.fnCol[.dbt.db;`t;`s;{upper value x}]};
    (.dbt.partDoms[]; get each .Q.dd[.dbt.db;] each `dom1`dom2)};
  (`dom1`dom2; (`a`b`A`B; `a`b`A`B));
  ([name: "new symbols are added to the sym file of each partition"])]

// The first row of the nested column is enumerated against dom1, the second against dom2.
t.feature`addColNestedDomains
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.withDomains[`dom1`dom2!(`a`b;`p`q)] {.Q.dd[.dbt.db;`2026.01.01`t`] set ([] n: (`dom1$`a`b; `dom2$enlist`p))}}]

t.assertTrue[{.dbt.errPrefix[{.dbt.m.addCol[.dbt.db;`t;`c;`x]};
    "EDOMAIN: Table is enumerated against several sym files: dom1, dom2. Pass a domain or set domaincheck to 0b"]};
  ([name: "every row of a nested column is read"])]

// A splayed table has one table directory, so fnCol processes it on the main thread, with or without secondary threads.
t.feature`fnColCallsOnce
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.calls: 0;
    .dbt.withDomains[enlist[`dom1]!enlist `a`b`c] {.Q.dd[.dbt.db;`t`] set ([] s: `dom1$`a`b; v: 0 1)}}]

t.assertMatch[{
    .dbt.m.fnCol[.dbt.db;`t;`v;{.dbt.calls+:1; `a`b x}];
    f: get .Q.dd[.dbt.db;`t`v];
    (.dbt.calls; key f; get[.Q.dd[.dbt.db;`dom1]] "j"$f)};
  (1; `dom1; `a`b);
  ([name: "the function is called once for a column that is not enumerated"])]

// setAttr and rmAttr keep the representation of a column of plain symbols, written by an earlier version.
t.feature`attrPlainSymbols
t.before[{
    .dbt.rmrf .dbt.db;
    .Q.dd[.dbt.db;`mysym] set enlist `a;
    .Q.dd[.dbt.db;`t`s] set `a`a`b;
    .Q.dd[.dbt.db;`t`.d] set enlist `s}]

t.assertMatch[{.dbt.m.setAttr[.dbt.db;`t;`s;`g]; {(type x; attr x)} get .Q.dd[.dbt.db;`t`s]}; (11h; `g);
  ([name: "setAttr does not enumerate"])]
t.assertMatch[{.dbt.m.rmAttr[.dbt.db;`t;`s]; {(type x; attr x)} get .Q.dd[.dbt.db;`t`s]}; (11h; `);
  ([name: "rmAttr does not enumerate"])]

// A file in place of the staging area makes the write fail before any column file is replaced.
t.feature`fnColStagingFailure
t.before[{
    .dbt.rmrf .dbt.db;
    {.Q.dd[.dbt.db;x,`t`] set ([] a: 1 2)} each `2026.01.01`2026.01.02;
    .Q.dd[.dbt.db;`flat] set ([] a: 1 2);
    .Q.dd[.dbt.db;`$"dbmaint.staging$"] set 0}]
t.after[{.dbt.rmrf .Q.dd[.dbt.db;`$"dbmaint.staging$"]}]

t.assertTrue[{10h ~ type .dbt.err {.dbt.m.fnCol[.dbt.db;`t;`a;neg]}}; ([name: "fnCol fails"])]
t.assertMatch[{{get x,`t`a} each .Q.dd[.dbt.db;] each `2026.01.01`2026.01.02}; (1 2; 1 2); ([name: "the columns are unchanged"])]
t.assertTrue[{10h ~ type .dbt.err {.dbt.m.fnCol[.dbt.db;`flat;`a;neg]}}; ([name: "fnCol on a flat table fails"])]
t.assertMatch[{get .Q.dd[.dbt.db;`flat]}; ([] a: 1 2); ([name: "the flat table is unchanged"])]


// sym holds the symbols of the partitioned trade and the splayed daily. kt is the parent of a foreign key.
// ex is compressed in 2026.01.01, n is a nested column.
.dbt.initMove:{[]
    .dbt.rmrf .dbt.db;
    .dbt.withDomains[`sym`kt!(`junk`a`b`c`N`Q; ([k: `x`y] v: 1 2))] {
        {.Q.dd[.dbt.db;x,`trade`] set ([] sym: `p#`sym$`a`a`b; ex: `sym$`N`Q`N; n: (`sym$`a`b; `sym$enlist`c; `sym$()); f: `kt$`x`y`x; px: 1 2 3f)} each `2026.01.01`2026.01.02;
        .Q.dd[.dbt.db;`daily`] set ([] sym: `sym$`a`b; v: 1 2);
        p: .Q.dd[.dbt.db;`2026.01.01`trade`ex];
        (p;17;2;6) set get p};
 };
.dbt.mpaths:{.Q.dd[.dbt.db;] each `2026.01.01`2026.01.02,\:x};
// @brief Resolve the enumerations of a column against the sym files on disk. Foreign keys are kept.
.dbt.res:{[c] t: type c; $[abs[t] within 20 76; $[11h=type d: @[get;.Q.dd[.dbt.db;key c];0]; d "j"$c; c]; t in 0 77h; .z.s each c; c]};
.dbt.vals:{{.dbt.res each get each .Q.dd[x;] each `sym`ex`n`f`px} each .dbt.mpaths`trade};
.dbt.doms:{{(key get x,`sym; key get x,`ex; key first get x,`n; key get x,`f)} each .dbt.mpaths`trade};

t.feature`moveDomain
t.before[{.dbt.initMove[]; .dbt.before: .dbt.vals[]; .dbt.sym: get .Q.dd[.dbt.db;`sym]}]

t.assertMatch[{.dbt.m.moveDomain[.dbt.db;`trade;`sym_trade]}; .dbt.mpaths`trade; ([name: "returns the table directories"])]
t.assertMatch[{.dbt.doms[]}; 2#enlist `sym_trade`sym_trade`sym_trade`kt;
  ([name: "every enumerated column of every partition, nested too; foreign keys are kept"])]
t.assertMatch[{.dbt.vals[]}; .dbt.before; ([name: "every column reads the same symbols"])]
t.assertMatch[{asc get .Q.dd[.dbt.db;`sym_trade]}; `N`Q`a`b`c; ([name: "the new sym file holds the symbols of the table"])]
t.assertMatch[{(attr get .Q.dd[.dbt.db;`2026.01.01`trade`sym]; -3 sublist value -21!.Q.dd[.dbt.db;`2026.01.01`trade`ex])}; (`p; 2 17 6i);
  ([name: "attributes and compression are kept"])]
t.assertMatch[{(key get .Q.dd[.dbt.db;`daily`sym]; get .Q.dd[.dbt.db;`sym])}; (`sym; .dbt.sym); ([name: "other tables and the old sym file are unchanged"])]
t.assertTrue[{.dbt.m.checkEnumDomains[.dbt.db;`trade]}; ([name: "checkEnumDomains passes"])]
t.assertTrue[{.dbt.noAux .dbt.db}; ([name: "staging and trash areas are removed"])]
t.assertMatch[{.dbt.m.moveDomain[.dbt.db;`trade;`sym_trade]}; `symbol$(); ([name: "nothing to move a second time"])]
t.assertMatch[{.dbt.m.moveDomain[.dbt.db;`daily;`sym_trade]; (key get .Q.dd[.dbt.db;`daily`sym]; value get .Q.dd[.dbt.db;`daily`sym])};
  (`sym_trade; `a`b); ([name: "a splayed table, to an existing sym file"])]

t.feature`moveDomainCols
t.before[{.dbt.initMove[]}]

t.assertMatch[{.dbt.m.moveDomain[.dbt.db;`trade;`sym_trade;([columns: `sym])]; .dbt.doms[]}; 2#enlist `sym_trade`sym`sym`kt;
  ([name: "only the given columns"])]
t.assertMatch[{.dbt.m.moveDomain[.dbt.db;`trade;`sym_trade;([columns: `ex`n])]; .dbt.doms[]}; 2#enlist `sym_trade`sym_trade`sym_trade`kt;
  ([name: "a column already on the sym file is left as it is"])]
t.assertError[{.dbt.m.moveDomain[.dbt.db;`trade;`sym_trade;([columns: `px`nope])]};
  "ENOTFOUND: Column(s) not enumerated against a sym file: px,nope"; ([name: "a column not enumerated against a sym file"])]

// A small table, so that the hooks can write partitions on the old sym file with .Q.en.
.dbt.initMove2:{[]
    .dbt.rmrf .dbt.db;
    {.Q.dd[.dbt.db;x,`trade`] set .Q.en[.dbt.db] ([] sym: `p#`a`a`b; px: 1 2 3f)} each `2026.01.01`2026.01.02;
    .dbt.hk: ();
 };
.dbt.hooks:{`afterStage`beforePublish`afterPublish!({.dbt.hk,: enlist (`afterStage; x`tdirs)}; {.dbt.hk,: enlist (`beforePublish; x`tdirs)}; {.dbt.hk,: enlist (`afterPublish; x`status)})};
.dbt.symDoms:{{key get .Q.dd[.dbt.db;x,`trade`sym]} each x};

t.feature`moveDomainHooks
t.before[{.dbt.initMove2[]}]

t.assertMatch[{.dbt.m.moveDomain[.dbt.db;`trade;`symt;.dbt.hooks[]]; .dbt.hk};
  ((`afterStage; .dbt.mpaths`trade); (`beforePublish; .dbt.mpaths`trade); (`afterPublish; `ok));
  ([name: "hooks run in order, with the table directories and the status"])]

t.feature`moveDomainHookInfo
t.before[{.dbt.initMove2[]}]

t.assertMatch[{.dbt.m.moveDomain[.dbt.db;`trade;`symt;([afterStage: {.dbt.hk,: enlist x}])]; first[.dbt.hk] `db`tname`domain`columns};
  (.dbt.db; `trade; `symt; enlist `sym);
  ([name: "a hook gets the database, the table, the sym file and the columns that move"])]

t.feature`moveDomainCatchUp
t.before[{.dbt.initMove2[]}]

t.assertMatch[{
    h: enlist[`afterStage]!enlist {.Q.dd[.dbt.db;`2026.01.03`trade`] set .Q.en[.dbt.db] ([] sym: `p#enlist `z; px: enlist 4f)};
    r: .dbt.m.moveDomain[.dbt.db;`trade;`symt;h];
    (count r; .dbt.symDoms `2026.01.01`2026.01.02`2026.01.03; last get .Q.dd[.dbt.db;`symt])};
  (3; `symt`symt`symt; `z);
  ([name: "a partition written after staging is staged and moved too"])]

t.feature`moveDomainChanged
t.before[{.dbt.initMove2[]}]

t.assertMatch[{
    h: `beforePublish`afterPublish!({.Q.dd[.dbt.db;`2026.01.02`trade`] upsert .Q.en[.dbt.db] ([] sym: enlist `a; px: enlist 4f)}; {.dbt.hk,: enlist x`status});
    e: .dbt.err {[h;y] .dbt.m.moveDomain[.dbt.db;`trade;`symt;h]}[h];
    (e like "ECHANGED: *"; .dbt.symDoms `2026.01.01`2026.01.02; .dbt.hk; .dbt.noAux .dbt.db)};
  (1b; `sym`sym; enlist `failed; 1b);
  ([name: "a partition written after the catch-up fails the call before any move"])]

t.feature`moveDomainHookFailure
t.before[{.dbt.initMove2[]}]

t.assertMatch[{
    e: .dbt.err {.dbt.m.moveDomain[.dbt.db;`trade;`symt;enlist[`afterStage]!enlist {'"writer did not pause"}]};
    (e; .dbt.symDoms `2026.01.01`2026.01.02; .dbt.noAux .dbt.db)};
  ("writer did not pause"; `sym`sym; 1b);
  ([name: "a failing hook stops the call before any move"])]
t.assertError[{.dbt.m.moveDomain[.dbt.db;`trade;`symt;enlist[`afterStage]!enlist 1]}; "EARGS: Hooks must be functions: afterStage";
  ([name: "a hook that is not a function"])]

// The failure is a read-only directory, made in beforePublish, so that the first partition is moved before the second
// fails. A process that ignores permissions (root, for example in CI) can write to it anyway, so the assertions only
// apply if the directory is really read-only.
t.feature`moveDomainRollback
t.before[{
    .dbt.initMove[];
    .dbt.before: .dbt.vals[];
    d: .Q.dd[.dbt.db;`2026.01.02`trade];
    .dbt.chmod["555"; d];
    .dbt.enforced: not @[{x set 1; 1b}; probe: .Q.dd[d;`probe]; {0b}];
    .dbt.rmrf probe;
    .dbt.chmod["755"; d]}]
t.after[{.dbt.chmod["755"; .Q.dd[.dbt.db;`2026.01.02`trade]]}]

t.assertTrue[{$[.dbt.enforced;
    10h ~ type .dbt.err {.dbt.m.moveDomain[.dbt.db;`trade;`sym_trade;enlist[`beforePublish]!enlist {.dbt.chmod["555"; .Q.dd[.dbt.db;`2026.01.02`trade]]}]};
    1b]}; ([name: "a failed move signals an error"])]
t.assertMatch[{$[.dbt.enforced; .dbt.doms[]; 2#enlist `sym`sym`sym`kt]}; 2#enlist `sym`sym`sym`kt;
  ([name: "the partition moved before the failure is moved back"])]
t.assertMatch[{.dbt.chmod["755"; .Q.dd[.dbt.db;`2026.01.02`trade]]; .dbt.vals[]}; .dbt.before; ([name: "every column reads as before"])]
t.assertTrue[{.dbt.noAux .dbt.db}; ([name: "staging and trash areas are removed after the rollback"])]

t.feature`moveDomainErrors
t.before[{.dbt.initMove[]}]

t.assertError[{.dbt.m.moveDomain[.dbt.db;`kt;`symt]}; "ETABLETYPE: moveDomain applies to splayed and partitioned tables, kt is flat. See fixFlatEnums";
  ([name: "a flat table"])]
t.assertError[{.dbt.m.moveDomain[.dbt.db;`trade;`$"1x"]}; "ENAME: Invalid name: 1x"; ([name: "invalid sym file name"])]
t.assertError[{.dbt.m.moveDomain[.dbt.db;`trade;`daily]}; "EEXIST: A table is named daily, a sym file cannot have the same name";
  ([name: "a sym file named like a table"])]
t.assertError[{.Q.dd[.dbt.db;`dct] set `a`b!1 2; .dbt.m.moveDomain[.dbt.db;`trade;`dct]}; "ETYPE: Not a sym file: dct"; ([name: "a file that is not a sym file"])]
t.assertError[{(.Q.dd[.dbt.db;`symz];17;2;6) set `a`b; .dbt.m.moveDomain[.dbt.db;`trade;`symz]};
  "EDOMAIN: Sym file symz is compressed and cannot be extended"; ([name: "a compressed sym file"])]
t.assertError[{.dbt.m.moveDomain[.dbt.db;`trade;`symt;enlist[`nope]!enlist 1]}; "EARGS: Unknown option(s): nope"; ([name: "unknown option"])]
t.assertError[{.dbt.m.moveDomain[.dbt.db;`trade]}; "EARGS: three or four parameters must be passed to moveDomain"; ([name: "wrong number of parameters"])]
t.assertMatch[{.dbt.doms[]}; 2#enlist `sym`sym`sym`kt; ([name: "nothing is changed by a failed check"])]

t.feature`moveDomainSegmented
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.segs: hsym `$(1_string .dbt.db),/:("_seg1";"_seg2");
    .dbt.rmrf each .dbt.segs;
    .dbt.os.mkdir .dbt.db;
    .dbt.withDomains[(enlist[`sym]!enlist `a`b`c`d)] {
        .Q.dd[.dbt.segs 0;`2026.01.01`t`] set ([] s: `sym$`a`b);
        .Q.dd[.dbt.segs 1;`2026.01.02`t`] set ([] s: `sym$`b`d)};
    .Q.dd[.dbt.db;`par.txt] 0: 1_' string .dbt.segs}]
t.after[{.dbt.rmrf each .dbt.segs}]

t.assertMatch[{
    r: .dbt.m.moveDomain[.dbt.db;`t;`symt];
    (count r; {key get x,`s} each r; .dbt.noAux each .dbt.segs)};
  (2; `symt`symt; 11b);
  ([name: "partitions of all segments, staged in each segment"])]

t.feature`planMoveDomain
t.before[{.dbt.initMove[]}]

t.assertMatch[{select path, status, detail from .dbt.m.plan[`moveDomain; (.dbt.db;`trade;`sym_trade)]};
  ([] path: .dbt.mpaths`trade; status: `ok`ok; detail: 2#enlist "moves sym,ex,n to sym_trade");
  ([name: "the columns that would move, foreign keys are left out"])]
t.assertMatch[{.dbt.m.plan[`moveDomain; (.dbt.db;`trade;`sym_trade;([columns: `sym]))]`detail};
  2#enlist "moves sym to sym_trade"; ([name: "only the given columns"])]
t.assertMatch[{r: .dbt.m.plan[`moveDomain; (.dbt.db;`trade;`daily)]; (r`status; r`detail)};
  (enlist `conflict; enlist "EEXIST: A table is named daily, a sym file cannot have the same name"); ([name: "a conflict"])]
t.assertMatch[{.dbt.doms[]}; 2#enlist `sym`sym`sym`kt; ([name: "plan does not change the database"])]


t.feature`fnColResult
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.calls: 0;
    .Q.dd[.dbt.db;`s`] set ([] a: 1 2; b: 3 4);
    .Q.dd[.dbt.db;`flat] set ([] a: 1 2; b: 3 4);
    .Q.dd[.dbt.db;`keyed] set ([k: `x`y] a: 1 2; b: 3 4)}]

t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`s;`a;{`p`q!x}]}; "ELENGTH: "]}; ([name: "fnCol rejects a dictionary of the same count (splayed)"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`flat;`a;{`p`q!x}]}; "ELENGTH: "]}; ([name: "fnCol rejects a dictionary of the same count (flat)"])]
t.assertMatch[{get .Q.dd[.dbt.db;`s`a]}; 1 2; ([name: "the splayed column is unchanged"])]
t.assertMatch[{.dbt.m.fnCol[.dbt.db;`flat;`a;{.dbt.calls+:1; x+10}]; (.dbt.calls; (get .Q.dd[.dbt.db;`flat])`a)}; (1; 11 12); ([name: "flat fnCol evaluates the function once and writes its result"])]
t.assertMatch[{.dbt.m.fnCol[.dbt.db;`keyed;`a;neg]; get .Q.dd[.dbt.db;`keyed]}; ([k: `x`y] a: -1 -2; b: 3 4); ([name: "fnCol on a keyed flat table"])]
t.assertMatch[{.dbt.m.fnCol[.dbt.db;`keyed;`k;reverse]; get .Q.dd[.dbt.db;`keyed]}; ([k: `y`x] a: -1 -2; b: 3 4); ([name: "fnCol on the key column of a keyed flat table"])]


// fnCol applies a function to several columns if it is given as (fn;`col1;`col2;...).
// Each assertion that changes the database builds it again.
.dbt.inputsDb:{[]
    .dbt.rmrf .dbt.db;
    .Q.dd[.dbt.db;`s`] set ([] a: 1 2; b: 3 4; c: 5 6);
    .Q.dd[.dbt.db;`flat] set ([] a: 1 2; b: 3 4; c: 5 6);
    .Q.dd[.dbt.db;`keyed] set ([k: `x`y] a: 1 2; b: 3 4);
    .Q.dd[.dbt.db;`2026.01.01`p`] set .Q.en[.dbt.db; ([] a: 1 2; b: 3 4; s: `p`q)];
    .Q.dd[.dbt.db;`2026.01.02`p`] set .Q.en[.dbt.db; ([] a: 11 12; b: 3 4; s: `p`q)];
    .Q.dd[.dbt.db;`2026.01.03`p`] set .Q.en[.dbt.db; ([] a: 1 2; s: `p`q)];
 };
.dbt.part: {[d;c] get .Q.dd[.dbt.db;(d;`p;c)]};

t.feature`fnColInputs
t.before[{.dbt.inputsDb[]}]

t.assertMatch[{.dbt.inputsDb[]; .dbt.m.fnCol[.dbt.db;`s;`a;(+;`b;`c)]; get each .Q.dd[.dbt.db;] each (`s`a;`s`b)}; (8 10;3 4); ([name: "binary function (splayed)"])]
t.assertMatch[{.dbt.inputsDb[]; .dbt.m.fnCol[.dbt.db;`s;`a;({x+y*z};`a;`b;`c)]; get .Q.dd[.dbt.db;`s`a]}; 16 26; ([name: "ternary function with the target as an input"])]
t.assertMatch[{.dbt.inputsDb[]; .dbt.m.fnCol[.dbt.db;`s;`a;(neg;`b)]; get .Q.dd[.dbt.db;`s`a]}; -3 -4; ([name: "unary function of another column"])]
t.assertMatch[{.dbt.inputsDb[]; .dbt.m.fnCol[.dbt.db;`s;`a;(neg;`a)]; get .Q.dd[.dbt.db;`s`a]}; -1 -2; ([name: "(fn;cname) is the same as fn"])]
t.assertMatch[{.dbt.inputsDb[]; .dbt.m.fnCol[.dbt.db;`flat;`a;(+;`b;`c)]; get .Q.dd[.dbt.db;`flat]}; ([] a: 8 10; b: 3 4; c: 5 6); ([name: "binary function (flat)"])]
t.assertMatch[{.dbt.inputsDb[]; .dbt.m.fnCol[.dbt.db;`keyed;`a;(*;`a;`b)]; get .Q.dd[.dbt.db;`keyed]}; ([k: `x`y] a: 3 8; b: 3 4); ([name: "binary function (keyed flat)"])]
t.assertMatch[{.dbt.inputsDb[]; r: .dbt.m.fnCol[.dbt.db;`p;`a;(+;`a;`b);2026.01.01 2026.01.02]; (r; .dbt.part[;`a] each `2026.01.01`2026.01.02`2026.01.03)};
    (.Q.dd[.dbt.db;] each (`2026.01.01`p;`2026.01.02`p); (4 6;14 16;1 2)); ([name: "binary function with a date selector (partitioned)"])]
t.assertMatch[{.dbt.inputsDb[]; .dbt.m.fnCol[.dbt.db;`p;`s;({`$string[x],'string y};`s;`a)];
    (get .Q.dd[.dbt.db;`sym]; key each .dbt.part[;`s] each `2026.01.01`2026.01.03; value .dbt.part[`2026.01.02;`s])};
    (`p`q`p1`q2`p11`q12; `sym`sym; `p11`q12); ([name: "a symbol result is enumerated against the sym file of the column"])]
t.assertTrue[{.dbt.inputsDb[]; .dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`p;`a;(+;`a;`b)]}; "ENOTFOUND: kdb+ object b not found at: "]}; ([name: "an input missing from a partition fails"])]
t.assertMatch[{.dbt.part[;`a] each `2026.01.01`2026.01.02}; (1 2;11 12); ([name: "a missing input leaves the column unchanged"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`flat;`a;(+;`a;`x)]}; "ENOTFOUND: Column x does not exist in flat"]}; ([name: "an input missing from a flat table fails"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`s;`a;(+;`a`b)]}; "EARGS: "]}; ([name: "column names must be symbol atoms"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`s;`a;(1;`b)]}; "EARGS: "]}; ([name: "the first item must be a function"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`s;`a;(+;`a;`b;`c)]}; "rank"]}; ([name: "a function of a different rank fails"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`flat;`a;enlist neg]}; "EARGS: "]}; ([name: "a function without columns fails"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`flat;`a;()]}; "EARGS: "]}; ([name: "an empty list fails"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`s;`a;(neg;`b;1)]}; "EARGS: "]}; ([name: "a column name that is not a symbol fails"])]
t.assertMatch[{get each .Q.dd[.dbt.db;] each (`s`a;`flat)}; (1 2;([] a: 1 2; b: 3 4; c: 5 6)); ([name: "failed calls leave the tables unchanged"])]
t.assertMatch[{.dbt.m.fnCol[.dbt.db;`flat;`a;`x`y`z]; (get .Q.dd[.dbt.db;`flat])`a}; `y`z; ([name: "a typed list still indexes the column"])]
t.assertTrue[{.dbt.inputsDb[]; .Q.dd[.dbt.db;`s`stale] set 7 8; .Q.dd[.dbt.db;`2026.01.03`p`b] set 7 8;
    .dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`s;`a;(neg;`stale)]}; "ENOTFOUND: Column stale does not exist in "]}; ([name: "a file that .d does not list is not an input (splayed)"])]
t.assertMatch[{.dbt.err {.dbt.m.fnCol[.dbt.db;`p;`a;(+;`a;`b)]}}; "ENOTFOUND: Column b does not exist in ", 1_string .Q.dd[.dbt.db;`2026.01.03`p];
    ([name: "a file that .d does not list is not an input (partitioned)"])]
t.assertMatch[{last .dbt.m.plan[`fnCol; (.dbt.db;`p;`a;(+;`a;`b))]`detail}; "ENOTFOUND: Column b does not exist in ", 1_string .Q.dd[.dbt.db;`2026.01.03`p];
    ([name: "plan reports an input that .d does not list"])]
t.assertMatch[{.dbt.part[;`a] each `2026.01.01`2026.01.02`2026.01.03}; (1 2;11 12;1 2); ([name: "an input that .d does not list leaves the column unchanged"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.fnCol[.dbt.db;`s;`stale;neg]}; "ENOTFOUND: Column stale does not exist in "]}; ([name: "a target that .d does not list fails"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.castCol[.dbt.db;`s;`stale;`float]}; "ENOTFOUND: Column stale does not exist in "]}; ([name: "castCol on a column that .d does not list fails"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.setAttr[.dbt.db;`p;`b;`s]}; "ENOTFOUND: Column b does not exist in "]}; ([name: "setAttr on a column that .d does not list fails"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.rmAttr[.dbt.db;`s;`stale]}; "ENOTFOUND: Column stale does not exist in "]}; ([name: "rmAttr on a column that .d does not list fails"])]
t.assertMatch[{(get .Q.dd[.dbt.db;`s`stale]; .dbt.part[`2026.01.03;`b])}; (7 8;7 8); ([name: "a target that .d does not list is unchanged"])]
t.assertMatch[{.dbt.m.plan[`castCol; (.dbt.db;`s;`stale;`float)]`detail}; enlist "ENOTFOUND: Column stale does not exist in ", 1_string .Q.dd[.dbt.db;`s];
    ([name: "plan reports a target that .d does not list"])]
t.assertMatch[{.dbt.inputsDb[]; {first .dbt.m.plan[`fnCol; (.dbt.db;`flat;`a;x)]`detail} each (enlist neg;())};
    2#enlist "EARGS: fnCol expects a function or a list of a function followed by column names"; ([name: "plan reports a function without columns"])]
t.assertMatch[{.dbt.m.plan[`fnCol; (.dbt.db;`p;`a;(+;`a;`b))]`status}; `ok`ok`conflict; ([name: "plan reports a missing input"])]
t.assertMatch[{last .dbt.m.plan[`fnCol; (.dbt.db;`p;`a;(+;`a;`b))]`detail}; "ENOTFOUND: Column b does not exist in ", 1_string .Q.dd[.dbt.db;`2026.01.03`p];
    ([name: "plan names the missing input"])]
t.assertMatch[{first .dbt.m.plan[`fnCol; (.dbt.db;`s;`a;(+;`a`b))]`detail}; "EARGS: fnCol expects a function or a list of a function followed by column names";
    ([name: "plan reports a malformed function"])]


// addTab checks the table type and the name against every layout.
t.feature`addTabCollisions
t.before[{
    .dbt.rmrf .dbt.db;
    .Q.dd[.dbt.db;`flat] set ([] a: 1 2);
    .Q.dd[.dbt.db;`s`] set ([] a: 1 2);
    {.Q.dd[.dbt.db;x,`p`] set ([] a: 1 2)} each `2026.01.01`2026.01.02}]

t.assertTrue[{.dbt.errStarts[{.dbt.m.addTab[.dbt.db;`x;([] a: 1 2);`typo]}; "ETABLETYPE: "]}; ([name: "addTab rejects an unknown table type"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addTab[.dbt.db;`flat;([] a: 1 2);`partitioned]}; "EEXIST: "]}; ([name: "partitioned table named like a flat table"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addTab[.dbt.db;`s;([] a: 1 2);`partitioned]}; "EEXIST: "]}; ([name: "partitioned table named like a splayed table"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addTab[.dbt.db;`p;([] a: 1 2);`flat]}; "EEXIST: "]}; ([name: "flat table named like a partitioned table"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addTab[.dbt.db;`p;([] a: 1 2);`splayed]}; "EEXIST: "]}; ([name: "splayed table named like a partitioned table"])]
t.assertMatch[{key .dbt.db}; `s#`2026.01.01`2026.01.02`flat`s; ([name: "nothing was created"])]


// plan agrees with the operation.
t.feature`planAgrees
t.before[{
    .dbt.rmrf .dbt.db;
    {.Q.dd[.dbt.db;x,`t`] set ([] a: 1 2; b: 3 4)} each `2026.01.01`2026.01.02;
    .Q.dd[.dbt.db;`2026.01.01`u] set ();
    .dbt.os.mkdir .Q.dd[.dbt.db;`2026.01.02`u]}]

t.assertTrue[{all .dbt.m.plan[`addCol; (.dbt.db;`t;`c)][`detail] like "EARGS: *"}; ([name: "plan reports a wrong number of parameters"])]
t.assertMatch[{.dbt.m.plan[`copyTab; (.dbt.db;`t;`u)]`status}; 2#`conflict; ([name: "plan reports a copyTab target that is an existing directory"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.copyTab[.dbt.db;`t;`u]}; "EEXIST: "]}; ([name: "copyTab fails before it changes anything"])]
t.assertMatch[{
    .Q.dd[.dbt.db;`2026.01.01`t`orphan] set 1 2;
    .dbt.m.plan[`addCol; (.dbt.db;`t;`c;0)]`status};
  `warning`ok; ([name: "an unrelated orphan file is a warning for addCol"])]
t.assertMatch[{count .dbt.m.addCol[.dbt.db;`t;`c;0]}; 2; ([name: "addCol accepts an unrelated orphan file"])]
t.assertMatch[{.dbt.m.plan[`addCol; (.dbt.db;`t;`orphan;0)]`status}; `conflict`ok; ([name: "an orphan file named like the new column is a conflict"])]


// listCols only needs the table in the most recent partition.
t.feature`listColsLatest
t.before[{
    .dbt.rmrf .dbt.db;
    .Q.dd[.dbt.db;`2026.01.01`other`] set ([] a: 1 2);
    .Q.dd[.dbt.db;`2026.01.02`t`] set ([] a: 1 2; b: 3 4)}]

t.assertMatch[{.dbt.m.listCols[.dbt.db;`t]}; `a`b; ([name: "listCols ignores older partitions without the table"])]


// plan agrees with the operation, part 2.
t.feature`planAgrees2
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.p1: .Q.dd[.dbt.db;`2026.01.01`t];
    {.Q.dd[.dbt.db;x,`t`] set ([] a: 1 2; b: 3 4)} each `2026.01.01`2026.01.02;
    .Q.dd[.dbt.db;`flat] set ([] a: 1 2; b: 3 4);
    .Q.dd[.dbt.db;`s`] set ([] a: 1 2; b: 3 4);
    .dbt.rmrf .Q.dd[.dbt.p1;`.d]}]

t.assertTrue[{(`conflict in .dbt.m.plan[`delCol; (.dbt.db;`t;`a)]`status) and 1 < count .dbt.err {.dbt.m.delCol[.dbt.db;`t;`a]}}; ([name: "a missing .d is a conflict for delCol, as the operation fails"])]
t.assertMatch[{first .dbt.m.plan[`renameCol; (.dbt.db;`t;`a;`c)]`status}; `conflict; ([name: "a missing .d is a conflict for renameCol"])]
t.assertMatch[{.dbt.m.plan[`delTab; (.dbt.db;`flat)]`action}; enlist "delete the file"; ([name: "delTab plan of a flat table"])]
t.assertMatch[{.dbt.m.plan[`delTab; (.dbt.db;`s)]`action}; enlist "move to the trash, then delete"; ([name: "delTab plan of a splayed table"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addTab[.dbt.db;`$"hidden$";([] a: 1 2);`splayed]}; "ENAME: "]}; ([name: "addTab rejects a name the loader skips"])]
t.assertMatch[{.dbt.m.plan[`addTab; (.dbt.db;`$"hidden$";([] a: 1 2);`splayed)]`status}; enlist `conflict; ([name: "addTab plan rejects a name the loader skips"])]
t.assertMatch[{key .dbt.db}; `s#`2026.01.01`2026.01.02`flat`s; ([name: "no table was created"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.reorderCols[.dbt.db;`s;`b`b]}; "EDUP: "]}; ([name: "reorderCols rejects duplicate columns (splayed)"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.reorderCols[.dbt.db;`flat;`b`b]}; "EDUP: "]}; ([name: "reorderCols rejects duplicate columns (flat)"])]
t.assertMatch[{.dbt.m.plan[`reorderCols; (.dbt.db;`s;`b`b)]`status}; enlist `conflict; ([name: "reorderCols plan reports duplicate columns"])]
t.assertMatch[{get .Q.dd[.dbt.db;`s`.d]}; `a`b; ([name: "the column order is unchanged"])]


// addMissingCols with a single partition that is the reference does nothing.
t.feature`addMissingColsSingle
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.p1: .Q.dd[.dbt.db;`2026.01.01`t];
    .Q.dd[.dbt.p1;`] set ([] a: 1 2)}]

t.assertMatch[{r: .dbt.m.plan[`addMissingCols; (.dbt.db;`t;.dbt.p1)]; (count r; first r`status)}; (1; `ok); ([name: "plan"])]
t.assertMatch[{.dbt.m.addMissingCols[.dbt.db;`t;.dbt.p1]}; `symbol$(); ([name: "the operation changes nothing"])]


// addMissingCols does not overwrite existing column files, and plan agrees.
t.feature`addMissingColsSafety
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.good: .Q.dd[.dbt.db;`2026.01.03`t];
    .dbt.p1: .Q.dd[.dbt.db;`2026.01.01`t];
    .dbt.p2: .Q.dd[.dbt.db;`2026.01.02`t];
    .Q.dd[.dbt.good;`] set ([] a: 1 2 3; b: 4 5 6; c: 7 8 9);
    .Q.dd[.dbt.p1;`] set ([] a: 1 2 3; b: 4 5 6);
    .Q.dd[.dbt.p2;`] set ([] a: 1 2 3; b: 4 5 6)}]

// c.1: a column file that .d does not list
t.assertTrue[{.Q.dd[.dbt.p2;`c] set 10 11 12; 1b}; ([name: "setup: unlisted column file"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addMissingCols[.dbt.db;`t;.dbt.good]}; "EEXIST: "]}; ([name: "an unlisted column file is not overwritten"])]
t.assertMatch[{(get .Q.dd[.dbt.p2;`c]; get .Q.dd[.dbt.p1;`.d])}; (10 11 12; `a`b); ([name: "nothing was changed in any partition"])]
t.assertMatch[{.dbt.m.plan[`addMissingCols; (.dbt.db;`t;.dbt.good)]`status}; `ok`conflict; ([name: "plan reports the unlisted column file as a conflict"])]
// a missing .d
t.assertTrue[{hdel .Q.dd[.dbt.p2;`c]; hdel .Q.dd[.dbt.p2;`.d]; 1b}; ([name: "setup: missing .d"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addMissingCols[.dbt.db;`t;.dbt.good]}; "ENOTFOUND: "]}; ([name: "a missing .d is an error"])]
t.assertMatch[{(get .Q.dd[.dbt.p2;`a]; key .Q.dd[.dbt.p1;`c])}; (1 2 3; ()); ([name: "the intact columns are unchanged and no partition was changed"])]
t.assertMatch[{.dbt.m.plan[`addMissingCols; (.dbt.db;`t;.dbt.good)]`status}; `ok`conflict; ([name: "plan reports the missing .d as a conflict"])]
t.assertMatch[{.dbt.m.plan[`addCol; (.dbt.db;`t;`z;0)]`status}; `ok`conflict`ok; ([name: "plan reports a missing .d as a conflict for addCol"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addCol[.dbt.db;`t;`z;0]}; "ENOTFOUND: "]}; ([name: "addCol fails if .d is missing"])]
t.assertMatch[{get .Q.dd[.dbt.p1;`.d]}; `a`b; ([name: "addCol changed no partition"])]
t.assertTrue[{.dbt.errStarts[{.dbt.m.delCol[.dbt.db;`t;`a]}; "ENOTFOUND: "]}; ([name: "delCol fails if .d is missing"])]
t.assertMatch[{get .Q.dd[.dbt.p1;`.d]}; `a`b; ([name: "delCol changed no partition"])]


// addMissingCols checks the files of the reference, and addCol does not touch the domain if it fails.
t.feature`addMissingColsReference
t.before[{
    .dbt.rmrf .dbt.db;
    .dbt.good: .Q.dd[.dbt.db;`2026.01.03`t];
    .dbt.p1: .Q.dd[.dbt.db;`2026.01.01`t];
    .dbt.p2: .Q.dd[.dbt.db;`2026.01.02`t];
    .Q.dd[.dbt.good;`] set ([] a: 1 2 3; b: 4 5 6; c: 7 8 9);
    .Q.dd[.dbt.p1;`] set ([] a: 1 2 3; b: 4 5 6);
    .Q.dd[.dbt.p2;`] set ([] a: 1 2 3; b: 4 5 6);
    hdel .Q.dd[.dbt.good;`c]}]

t.assertTrue[{.dbt.errStarts[{.dbt.m.addMissingCols[.dbt.db;`t;.dbt.good]}; "ENOTFOUND: "]}; ([name: "a column file listed in the reference .d is missing"])]
t.assertMatch[{(get .Q.dd[.dbt.p1;`.d]; get .Q.dd[.dbt.p2;`.d])}; (`a`b;`a`b); ([name: "no target partition was changed"])]
t.assertMatch[{.dbt.m.plan[`addMissingCols; (.dbt.db;`t;.dbt.good)]`status}; `conflict`conflict; ([name: "plan reports the incomplete reference"])]

t.before[{
    .dbt.rmrf .dbt.db;
    .Q.dd[.dbt.db;`2026.01.01`t`] set ([] a: 1 2);
    .Q.dd[.dbt.db;`2026.01.02`t`] set ([] a: 1 2);
    .dbt.sym: .Q.dd[.dbt.db;`sym];
    .dbt.sym set `old;
    hdel .Q.dd[.dbt.db;`2026.01.01`t`.d]}]
t.assertTrue[{.dbt.errStarts[{.dbt.m.addCol[.dbt.db;`t;`s;`brandNew]}; "ENOTFOUND: "]}; ([name: "addCol fails if a .d is missing"])]
t.assertMatch[{get .dbt.sym}; `old; ([name: "the sym file was not changed"])]


t.teardown[];
.dbt.rmrf .dbt.db;
.dbt.rmrf .dbt.logFile;

report: t.getReport[];
failed: select feature, name, status, details from report where status in `fail`error;
-1 string[count report], " assertions, ", string[count failed], " failed";
{-1 string[x`status]," ",string[x`feature],": ",x`name;
  -1 "  expected: ",.Q.s1 x[`details;`expected];
  -1 "  actual:   ",.Q.s1 x[`details;`actual]} each failed;
if["-junit" in .z.x; hsym[`$.z.x 1+.z.x?"-junit"] 0: t.junitReport report];
if[not "-debug" in .z.x; exit `int$0<count failed];
