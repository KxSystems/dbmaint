
/
    @file
        dbmaint.q

    @description
        Database Maintenance.

        Multi-file changes are ordered so that every intermediate state can be loaded and queried, see
        https://code.kx.com/kdb-x/how_to/interact_with_databases/atomicity.html
        - a column file is written before it is listed in .d, and removed from .d before it is deleted
        - additions are made in the most recent partition last, removals there first
        - new table directories are written to a staging area and moved into place in one rename
        - deleted table directories are moved to a trash area before they are deleted
        Staging and trash areas are $-suffixed directories in the database (or segment) root, so the loader ignores them.
\

os:use`kx.os;

// @brief Signal an error whose message starts with a stable error code, e.g. "EEXIST: Column x exists in t".
// @param code symbol Error code.
// @param msg string Error description.
fail:{[code:`s;msg] 'string[code],": ",msg};

// Logging

logger:(::);

// @brief Set the logger used by the maintenance functions.
// @param l dict Logger with info, warn and error functions, each taking a string, e.g. one created by kx.log's createLog.
setLogger:{[l]
    if[not 99h ~ type l; fail[`ELOGGER] "Logger must be a dictionary"];
    if[not all `info`warn`error in key l; fail[`ELOGGER] "Logger must have info, warn and error functions"];
    .z.m.logger:l;
 };

// @brief Get the logger used by the maintenance functions.
// Creates a logger with kx.log's createLog on first use if none was set by setLogger.
// @return dict Logger.
getLogger:{[]
    if[(::) ~ logger; .z.m.logger:(use`kx.log)[`createLog][]];
    logger
 };

logInfo:{getLogger[][`info] x;};
logWarn:{getLogger[][`warn] x;};
logError:{getLogger[][`error] x;};
logDebug:{l:getLogger[]; if[`debug in key l; l[`debug] x];};

// @brief Short string representation of a parameter for log messages.
fmtArg:{[x] $[.Q.qt x; "<table of ",string[count x]," rows>"; 100<count s:.Q.s1 x; (97#s),"..."; s]};

// @brief Wrap a maintenance function so that its start, completion and failure are logged.
// @param name symbol Function name.
// @param variadic boolean 1b if fn takes its parameters as a single list.
// @param fn function Function to wrap.
// @return function Variadic function.
logged:{[name;variadic;fn]
    ('[{[name;variadic;fn;p]
        logInfo string[name],"[",("; " sv fmtArg each p),"] started";
        st:.z.p;
        r:@[$[variadic; fn; .[fn]]; p; {[name;e] logError string[name]," failed: ",e; 'e}[name]];
        logInfo string[name]," completed in ",string[.z.p-st],$[11h ~ type r; ", changed ",string[count r]," table(s)"; ""];
        r
     }[name;variadic;fn];enlist])
 };


// @brief Check if a table exists in all partitions of a database.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
checkTabExistence:{[db:getFSym;tname:`s]
    if[tname in key db; :1b];
    checkTablePathsExist buildTablePaths[db;tname];
    1b
 };


// @brief Table directories of a partitioned table, without the partitions that do not have the table,
// which checkTabExistence reports. Fails if no partition has the table.
// @param db fileSymbol Path to database root.
// @param tname symbol Table name.
// @return fileSymbols
existingTablePaths:{[db:`s;tname:`s]
    p: buildTablePaths[db;tname];
    if[0=count e: p where {not ()~key x} each p; checkTablePathsExist p];
    e
 };

// @brief Check table partitions if column order files (`.d`) match column file list.
// i.e. table directory is not missing any column files
// and does not have unknown column files. Partitions without the table are skipped, see checkTabExistence.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
checkColFiles:{[db:getFSym;tname:`s]
    t:getTableType[db;tname];
    if[`flat ~ t; :0b];
    check1ColFiles each $[`splayed ~ t; enlist .Q.dd[db;tname];
        existingTablePaths[db;tname]];
    1b
 }

// @brief Check all table partitions if column order files (`.d`) files are the same.
// Partitions without the table are skipped, see checkTabExistence.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
checkDotDEquality:{[db:getFSym;tname:`s]
    if[not `partOrMissing ~ getTableType[db;tname]; :0b];
    d:differ get each .Q.dd[;`.d] each p:existingTablePaths[db;tname];
    if[1< sum d;
        fail[`EDOTD] ".d mismatch at: ", 1_string first 1_p where d];
    1b
 }

// @brief Check that each column of a table is enumerated against at most one sym file, in all partitions.
// A query over partitions enumerated against different sym files treats the same symbol as different values,
// for example in select by. Reads every column of the table. Foreign keys are not reported.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
checkEnumDomains:{[db:getFSym;tname:`s]
    t: getTableType[db;tname];
    if[`flat ~ t; :0b];
    / partitions without the table are reported by checkTabExistence
    tdirs: $[`splayed ~ t; enlist .Q.dd[db;tname]; existingTablePaths[db;tname]];
    d: {[tdir] c!allDomains each get each .Q.dd[tdir;] each c: getColNames tdir} peach tdirs;
    c: distinct raze key each d;
    / tables in the root are the domains of foreign keys
    v: {[d;c] distinct raze d @\: c}[d] each c;
    v: v except\: key[db] except symFiles db;
    if[count m: where 1<count each c!v;
        fail[`EMIXEDDOMAIN] "Column(s) enumerated against several sym files: ",
            "; " sv {string[x], " (", (", " sv string y), ")"}'[m; (c!v) m]];
    1b
 };

// @brief Check that no flat table in the database root has a column enumerated against a sym file.
// Flat tables are loaded whole, so they do not need enumerations, which tie them to the sym file.
// They usually come from saving a query result of a splayed or partitioned table. Foreign keys are not reported.
// @param db string|symbol|file symbol Path to database root.
checkFlatEnums:{[db:getFSym]
    r: flatEnumCols db;
    if[count r;
        fail[`EFLATENUM] "Enumerated column(s) in flat table(s), fix with fixFlatEnums: ", ", " sv {string[x],".",string y}'[r`tname;r`cname]];
    1b
 };

// @brief Run the health checks and report the result of each, instead of failing on the first problem.
// checkFlatEnums runs once for the database, the other checks once for each table.
// checkEnumDomains reads every column of every table, so on a large database it takes long: exclude it to run only
// the checks that read directories and .d files.
// @param db string|symbol|file symbol Path to database root.
// @param tnames symbol|symbols Optional: tables to check. An empty list checks every table: the flat and splayed
//      tables in the database root and the tables found in any partition.
// @param exclude symbol|symbols Optional: names of health checks to leave out, for example `checkEnumDomains.
// @return table One row per check and table with columns check, table (null for checkFlatEnums), status
//      (`ok, `fail, or `na if the check does not apply to the table) and detail (the error of a failed check).
checkHealth:('[{[p]
    if[not count[p] within 1 3; fail[`EARGS] "one to three parameters must be passed to checkHealth"];
    db: getFSym first p;
    if[()~key db; fail[`ENOTFOUND] "kdb+ object not found at: ", 1_string db];
    tnames: $[(1<count p) and 0<count p 1; (),p 1; dbTables db];
    exclude: $[3=count p; (),p 2; `$()];
    if[count u: exclude except healthChecks; fail[`EARGS] "Unknown health check(s): ", "," sv string u];
    tc: (1_healthChecks) except exclude;
    r: $[`checkFlatEnums in exclude; (); enlist runCheck[db;`checkFlatEnums;`]];
    r,: raze {[db;tc;tname] runCheck[db;;tname] each tc}[db;tc] each tnames;
    flip `check`table`status`detail!$[count r; flip r; (`$();`$();`$();())]
 };enlist]);

// Names of the health checks, the one for the whole database first.
healthChecks: `checkFlatEnums`checkTabExistence`checkColFiles`checkDotDEquality`checkEnumDomains;

// @brief Run one health check with its error trapped.
// @param db fileSymbol Path to database root.
// @param c symbol Name of the health check.
// @param tname symbol Table name, null for checkFlatEnums.
// @return list (check; table; status; detail).
runCheck:{[db;c;tname]
    f: (healthChecks!(checkFlatEnums;checkTabExistence;checkColFiles;checkDotDEquality;checkEnumDomains)) c;
    r: .[f; $[null tname; enlist db; (db;tname)]; {x}];
    (c; tname), $[r ~ 1b; (`ok; ""); r ~ 0b; (`na; $[c ~ `checkDotDEquality; "only applies to partitioned tables"; "does not apply to flat tables"]); (`fail; r)]
 };

// @brief Names of the tables of a database: the flat and splayed tables in the root and the tables of every partition.
// A flat table is recognised by the header of its file, so no file is loaded.
// @param db fileSymbol Path to database root.
// @return symbols Sorted table names.
dbTables:{[db:`s]
    root: rootPaths db;
    isDir: {not x~key x} each root;
    splayed: root where isDir & {`.d in key x} each root;
    flat: f where isTableFile each f: root where not isDir;
    part: raze {k where not (k: key x) like "*$"} each partitionPaths db;
    asc distinct (last each ` vs/: splayed, flat), part
 };

// @brief True if a file holds a table or a keyed table, from the first bytes of the file.
// @param f fileSymbol
isTableFile:{[f]
    h: @[read1; (f;0;4); {0x}];
    $[(4>count h) or not 0xff01 ~ 2#h; 0b; 0x62=h 2; 1b; (0x63=h 2) and 0x62=h 3]
 };

// @brief Add a new table to all partitions of a database.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol New table name.
// @param data table New table data.
// @param tabletype symbol `splayed`partOrMissing or `flat.
// @param opt dict optional parameters as a dictionary with keys:
//      - domain symbol Sym file (domain) name. Default: `sym, see pickDomain. Only used if table has symbol columns. Otherwise ignored.
//      - domaincheck boolean Default: 1b. Fail if no domain is given and the database has sym files but none named sym.
//      - compparam int[3]|dict Default: 0 0 0. Compression parameter passed to `set`.
// Columns enumerated against a sym file in memory are written as symbols to a flat table and are enumerated
// against the domain otherwise. Foreign keys are kept.
// @return fileSymbols Paths of the new table: the flat table file, or its table directories in partition order.
addTab:logged[`addTab;1b] {[p]
    if[not count[p] in 4 5; fail[`EARGS] "four or five parameters must be passed to addTab"];
    (db:getFSym;tname:getName;data; tabletype:`s):4#p;
    opt: ([domain:`; domaincheck:1b; compparam: 0 0 0i]);
    if[5=count p; opt,:p 4;];

    if[not tabletype in `flat`splayed`partitioned;
        fail[`ETABLETYPE] "Table type must be flat, splayed or partitioned, not ", string tabletype];
    tdirs: addTabPaths[db;tname;tabletype];
    data: symValuesTab data;
    if[tabletype ~ `flat;
        (.Q.dd[db;tname], $[99h ~ type opt`compparam;enlist;] opt`compparam) set data;
        logInfo "Added flat table ", 1_string .Q.dd[db;tname];
        :tdirs];

    part: tabletype ~ `partitioned;
    if[any isSymCol each flip 0!data; data: .Q.ens[db;data;pickDomain[db;opt;`$()]]];
    id: newRunId[];
    latestLast[add1Tab[part;id;"i"$opt`compparam;data]; tdirs];
    removeAux[auxPath[`staging;id;part] each tdirs; part];
    byPartition tdirs
 };

// @brief Paths of a new table. Fails if the name is used by a table of any type: a flat or splayed table in
// the database root, or a table in any partition.
// @param tabletype symbol `flat, `splayed or `partitioned.
// @return fileSymbols The flat file, the splayed directory or the partition table directories.
addTabPaths:{[db;tname;tabletype]
    checkTablePathsNotExist (enlist .Q.dd[db;tname]), buildTablePaths1 . (db;tname);
    $[tabletype ~ `partitioned; buildTablePaths[db;tname]; enlist .Q.dd[db;tname]]
 };

// @brief Delete a table from a database.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @return fileSymbols Paths of the deleted table: the flat table file, or its table directories in partition order.
delTab:logged[`delTab;0b] {[db:getFSym;tname:`s]
    t:getTableType[db;tname];
    if[t ~ `flat;
        hdel .Q.dd[db;tname];
        logInfo "Deleted flat table ", 1_string .Q.dd[db;tname];
        :enlist .Q.dd[db;tname]];
    part: `partOrMissing ~ t;
    tdirs: $[part; checkTablePathsExist buildTablePaths[db;tname]; enlist .Q.dd[db;tname]];
    id: newRunId[];
    logInfo "Phase 1/2: moving table directories to trash";
    latestFirst[trash1Tab[part;id]; tdirs];
    logInfo "Phase 2/2: deleting trash";
    trash: auxPath[`trash;id;part] each tdirs;
    @[{[part;trash] rmrf peach trash; removeAux[trash;part]}[part];
        trash;
        {logWarn "Could not delete trash, remove it manually: ", x}];
    byPartition tdirs
  };

// @brief Rename a table.
// @param db string|symbol|file symbol Path to database root.
// @param old symbol Current table name.
// @param new symbol New table name.
// @return fileSymbols Paths of the renamed table under its new name, in partition order.
renameTab:logged[`renameTab;0b] {[db:getFSym;old:`s;new:getName]
    if[old ~ new; fail[`ESAME] "New table name must be different from old table name"];
    if[old in key db;
        if[new in key db;
            fail[`EEXIST] "kdb+ object ", string[new], " found at: ", 1_ string db];
        rename[.Q.dd[db;old]; .Q.dd[db;new]];
        logInfo "Renamed ", (1_string .Q.dd[db;old]), " to ", 1_string .Q.dd[db;new];
        :enlist .Q.dd[db;new]];
    tdirs: checkTablePathsExist buildTablePaths[db;old];
    checkTablePathsNotExist buildTablePaths[db;new];
    latestLast[rename1Tab[new]; tdirs];
    sibling[new] each byPartition tdirs
 };

// @brief Copy a table.
// @param db string|symbol|file symbol Path to database root.
// @param src symbol Current table name.
// @param dst symbol New table name.
// @return fileSymbols Paths of the new copy, in partition order.
copyTab:logged[`copyTab;0b] {[db:getFSym;src:`s;dst:getName]
    if[src ~ dst; fail[`ESAME] "Target table name must be different from source table name"];
    part: not src in key db;
    tdirs: $[part;
        [t: checkTablePathsExist buildTablePaths[db;src];
         checkTablePathsNotExist buildTablePaths[db;dst];
         t];
        [if[dst in key db;
            fail[`EEXIST] "kdb+ object ", string[dst], " found at: ", 1_ string db];
         enlist .Q.dd[db;src]]];
    id: newRunId[];
    latestLast[copy1Tab[part;id;dst]; tdirs];
    removeAux[auxPath[`staging;id;part] each sibling[dst] each tdirs; part];
    sibling[dst] each byPartition tdirs
 };

// @brief Reorder the columns across all partitions of a table.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @param order symbols New ordering of the columns (some or all).
// @return fileSymbols Paths of the changed table: the flat table file, or its table directories in partition order.
reorderCols:logged[`reorderCols;0b] {[db:getFSym;tname:`s;order]
    order,:();
    t: getTableType[db;tname];
    if[t ~ `flat;
        verifyReorderCols[order;cols get db, tname];
        (.Q.dd[db;tname], getCompParam[.Q.dd[db;tname]]) set order xcols get db, tname;
        logInfo "Reordered columns of ", 1_string .Q.dd[db;tname];
        :enlist .Q.dd[db;tname]];
    paths: $[`splayed ~ t; enlist .Q.dd[db;tname]; checkTablePathsExist buildTablePaths[db;tname]];
    order verifyReorderCols/: get each paths,\: `.d;
    reorder1Cols[;order] peach paths;
    byPartition paths
  };



// @brief Add a column to a database table.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @param cname symbol Column name.
// @param default any Default value of the column.
// @param opt dict optional parameters as a dictionary with keys:
//      - domain symbol Sym file (domain) name. Default: the sym file the other columns of the table are enumerated
//        against, see pickDomain. Only used if default is a symbol. Otherwise ignored.
//      - domaincheck boolean Default: 1b. Fail if the domain cannot be chosen, or differs from that of the table.
//      - compparam int[3] Default: 0 0 0. Compression parameter passed to `set`.
// @return fileSymbols Paths of the changed table: the flat table file, or its table directories in partition order.
addCol:logged[`addCol;1b] {[p]
    if[not count[p] in 4 5; fail[`EARGS] "four or five parameters must be passed to addCol"];
    (db:getFSym;tname:`s;cname:getName;default):4#p;
    opt: ([domain:`; domaincheck:1b; compparam: 0 0 0i]);
    if[5=count p; opt,:p 4;];
    default: symValues default;
    t: getTableType[db;tname];
    if[t ~ `flat;
        tab: get db, tname;
        if[cname in cols tab;
            fail[`EEXIST] "Column ", (string cname), " already exists in ", string tname];
        / the whole file is rewritten: it keeps its compression unless compparam is given
        cp: $[(5=count p) and `compparam in key p 4; "i"$opt`compparam; getCompParam .Q.dd[db;tname]];
        (.Q.dd[db;tname], cp) set @[tab; cname; :; (count tab)#enlist default];
        logInfo "Added column ", string[cname], " to ", 1_string .Q.dd[db;tname];
        :enlist .Q.dd[db;tname]];
    tdirs: checkColPathNotExist[cname] $[`splayed ~ t;
        enlist .Q.dd[db;tname]; checkTablePathsExist buildTablePaths[db;tname]];
    checkDotDExist tdirs;
    / enumerate after the checks: it appends new symbols to the domain
    if[11h=abs type default;
        default:.Q.dd[db;pickDomain[db;opt;tabDomains[db;last byPartition tdirs]]]?default];
    latestLast[add1Col[;cname;default;"i"$opt`compparam]; tdirs];
    byPartition tdirs
 };

// @brief Signal an error because deleting a column would leave a table without columns.
failLastCol:{[cname:`s;tdir:`s]
    fail[`ELASTCOL] "Cannot delete the only column ", string[cname], " of ", 1_string[tdir], ", use delTab to delete the table"};

// @brief Delete a column from a database table.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @param cname symbol Column name.
// @return fileSymbols Paths of the changed table: the flat table file, or its table directories in partition order.
delCol:logged[`delCol;0b] {[db:getFSym;tname:`s;cname:`s]
    t:getTableType[db;tname];
    if[t ~ `flat;
        if[not cname in cols get db, tname;
            fail[`ENOTFOUND] "Column ", (string cname)," does not exist in ", string tname];
        if[1=count cols get db, tname; failLastCol[cname; .Q.dd[db;tname]]];
        (.Q.dd[db;tname], getCompParam[.Q.dd[db;tname]]) set (enlist cname) _  get db, tname;
        logInfo "Deleted column ", string[cname], " from ", 1_string .Q.dd[db;tname];
        :enlist .Q.dd[db;tname]];
    tdirs: checkColPathExist[cname] $[`splayed ~ t; enlist .Q.dd[db;tname];
      checkTablePathsExist buildTablePaths[db;tname]];
    checkDotDExist tdirs;
    if[count last1: tdirs where 1=count each get each .Q.dd[;`.d] each tdirs; failLastCol[cname; first last1]];
    logInfo "Phase 1/2: removing ", string[cname], " from .d files";
    latestFirst[{[cname;tdir]
        setDotD[tdir; get[.Q.dd[tdir;`.d]] except cname];
        logInfo "Removed ", string[cname], " from ", 1_string .Q.dd[tdir;`.d]
        }[cname]; tdirs];
    logInfo "Phase 2/2: deleting ", string[cname], " column files";
    del1ColFiles[cname] peach tdirs;
    byPartition tdirs
  };

// @brief Rename a column across all partitions of a table.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @param old symbol Current column name.
// @param new symbol New column name.
// @return fileSymbols Paths of the changed table: the flat table file, or its table directories in partition order.
renameCol:logged[`renameCol;0b] {[db:getFSym;tname:`s;old:`s;new:getName]
    if[old ~ new; fail[`ESAME] "New column name must be different from old column name"];
    t: getTableType[db;tname];
    if[t ~ `flat;
        if[not old in cols get db, tname;
            fail[`ENOTFOUND] "Column ", (string old)," does not exist in ", string tname];
        if[new in cols get db, tname;
            fail[`EEXIST] "Column ", (string new)," exists in ", string tname];
        (.Q.dd[db;tname], getCompParam[.Q.dd[db;tname]]) set (enlist[old]!enlist new) xcol get db, tname;
        logInfo "Renamed column ", string[old], " to ", string[new], " in ", 1_string .Q.dd[db;tname];
        :enlist .Q.dd[db;tname]];
    tdirs: checkColPathExist[old] $[`splayed ~ t;
        enlist .Q.dd[db;tname]; checkTablePathsExist buildTablePaths[db;tname]];
    checkColNotInDir[new] each tdirs;
    checkDotDExist tdirs;
    logInfo "Phase 1/3: linking ", string[new], " to ", string old;
    link1Col[old;new] peach tdirs;
    logInfo "Phase 2/3: renaming ", string[old], " to ", string[new], " in .d files";
    {[old;new;tdir]
        colNames: get .Q.dd[tdir;`.d];
        setDotD[tdir; @[colNames; where colNames=old; :; new]];
        logInfo "Renamed ", string[old], " to ", string[new], " in ", 1_string .Q.dd[tdir;`.d]
        }[old;new] peach tdirs;
    logInfo "Phase 3/3: deleting old column names ", string old;
    del1ColFiles[old] peach tdirs;
    byPartition tdirs
 };

// @brief Copy a column across all partitions of a table.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @param srcCol symbol Column name whose data will be copied.
// @param dstCol symbol New column name that will be created.
// @return fileSymbols Paths of the changed table: the flat table file, or its table directories in partition order.
copyCol:logged[`copyCol;0b] {[db:getFSym;tname:`s;srcCol:`s;dstCol:getName]
    if[srcCol ~ dstCol; fail[`ESAME] "Source and destination column names must be different"];
    t:getTableType[db;tname];
    if[t ~ `flat;
        if[not srcCol in cols get db, tname;
            fail[`ENOTFOUND] "Column ", (string srcCol)," does not exist in ", string tname];
        if[dstCol in cols get db, tname;
            fail[`EEXIST] "Column ", (string dstCol)," exists in ", string tname];
        (.Q.dd[db;tname], getCompParam[.Q.dd[db;tname]]) set ![;();0b;(enlist dstCol)!enlist srcCol] get db, tname;
        logInfo "Copied column ", string[srcCol], " to ", string[dstCol], " in ", 1_string .Q.dd[db;tname];
        :enlist .Q.dd[db;tname]];
    tdirs: checkColPathExist[srcCol] $[`splayed ~ t; enlist .Q.dd[db;tname];
        checkTablePathsExist buildTablePaths[db;tname]];
    checkColNotInDir[dstCol] each tdirs;
    checkDotDExist tdirs;
    latestLast[copy1Col[;srcCol;dstCol]; tdirs];
    byPartition tdirs
 };

// @brief Apply a function to a column across all partitions of a table.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @param cname symbol Column name.
// @param fn function|list Unary function to apply to the column, or (fn;`col1;`col2;...): a function applied to the
//      given columns, whose result replaces cname.
// @param dates date|date[] Optional: date or list of dates to restrict to.
// @return fileSymbols Paths of the table whose column was rewritten, in partition order. Partitions where fn did not change the column are left out.
// @param enum boolean 1b to enumerate symbols in the results, 0b to write them as they are (setAttr, rmAttr).
fnColImpl:{[enum;p]
    if[not count[p] in 4 5; fail[`EARGS] "four or five parameters must be passed to fnCol"];
    (db:getFSym;tname:`s;cname:`s):3#p;
    f: fnColInputs[cname;p 3];
    t: getTableType[db;tname];
    if[(5=count p) and not t ~ `partOrMissing;
        fail[`ETABLETYPE] "A date selector only applies to partitioned tables, ",string[tname]," is ",string t];
    if[t ~ `flat;
        c: cols get db, tname;
        {[tname;c;k] if[not k in c; fail[`ENOTFOUND] "Column ", (string k)," does not exist in ", string tname]}[tname;c]
            each distinct cname,f 1;
        t0: get db, tname;
        kc: keys t0;
        tab: 0!t0;
        newVal: f[0] . tab f 1;
        checkFnResult[newVal; count tab; cname; 1_string .Q.dd[db;tname]];
        tab: @[tab; cname; :; newVal];
        id: newRunId[];
        replaceFlat[id; .Q.dd[db;tname]; $[count kc; kc xkey tab; tab]];
        removeAux[enlist auxPath[`staging;id;0b;.Q.dd[db;tname]]; 0b];
        logInfo "Updated column ", string[cname], " in ", 1_string .Q.dd[db;tname];
        :enlist .Q.dd[db;tname]];
    tdirs: $[t ~ `splayed; enlist .Q.dd[db;tname];
        checkTablePathsExist buildTablePaths . (db;tname), $[5=count p;enlist p 4;()]];
    tdirs: byPartition {[tdirs;k] checkColPathExist[k] tdirs}/[tdirs; distinct cname,f 1];
    / a file that .d does not list is not a column of the table
    {[ks;tdir] if[count m: ks except getColNames tdir;
        fail[`ENOTFOUND] "Column ", string[first m], " does not exist in ", 1_string tdir]}[distinct cname,f 1] each tdirs;
    part: t ~ `partOrMissing;
    id: newRunId[];
    en: $[enum; fnColEnum[db;cname;tdirs]; ()!()];
    / without secondary threads every table directory is processed on the main thread, which can extend a sym file
    main: (0=system "s") or 1=count tdirs;
    r: $[main; fn1Col[db;part;id;en;1b;;cname;f] each tdirs; fn1Col[db;part;id;en;0b;;cname;f] peach tdirs];
    / peach threads cannot extend a sym file, so partitions whose result has new symbols are redone on the main thread
    retry: where r ~\: `retry;
    redone: fn1Col[db;part;id;en;1b;;cname;f] each tdirs retry;
    / only the partitions that were rewritten have a staging directory
    done: tdirs asc (where r ~\: 1b), retry where redone;
    if[count done; {[id;part;done;area] removeAux[auxPath[area;id;part] each done; part]}[id;part;done] each `staging`trash];
    done
    };
fnCol:logged[`fnCol;1b] fnColImpl[1b];

// @brief The function of fnCol and the columns it is applied to.
// @param cname symbol Column name.
// @param f function|list A function applied to cname, or (fn;`col1;`col2;...). Any other general list is rejected,
//      because indexing it could return a list of the count of the column.
// @return list (fn; input column names).
fnColInputs:{[cname;f]
    if[not 0h=type f; :(f;enlist cname)];
    if[not (1<count f) and (100h<=type first f) and all -11h=type each 1_f;
        fail[`EARGS] "fnCol expects a function or a list of a function followed by column names"];
    (first f;1_f)
 };

// @brief Cast a column to a given type.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @param cname symbol Column name.
// @param typ short|char|symbol Type to cast column to. Pass "string" to cast to string type.
// @param dates date|date[] Optional: date or list of dates to restrict to.
// @return fileSymbols See fnCol.
castCol:logged[`castCol;1b] {[p]
    if[not count[p] in 4 5; fail[`EARGS] "four or five parameters must be passed to castCol"];
    fn: $["string" ~ p 3; string; p[3]$];
    fnColImpl[1b] (3#p),fn,$[5=count p;enlist last p;()]
    };

// @brief Set an attribute on a column.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @param cname symbol Column name.
// @param attrb symbol Attribute (s, u, p, g).
// @param dates date|date[] Optional: date or list of dates to restrict to.
// @return fileSymbols See fnCol.
setAttr:logged[`setAttr;1b] {[p]
    if[not count[p] in 4 5; fail[`EARGS] "four or five parameters must be passed to setAttr"];
    / an attribute does not change the representation of the column, so symbols are not enumerated
    fnColImpl[0b] (3#p),(p[3]#),$[5=count p;enlist last p;()]
    };

// @brief Remove an attribute from a column.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @param cname symbol Column name.
// @param dates date|date[] Optional: date or list of dates to restrict to.
// @return fileSymbols See fnCol.
rmAttr:logged[`rmAttr;1b] {[p]
    if[not count[p] in 3 4; fail[`EARGS] "three or four parameters must be passed to rmAttr"];
    fnColImpl[0b] (3#p),(`#),$[4=count p;enlist last p;()]
    };

// @brief Add missing columns across all partitions of a table.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @param goodTdir string|symbol|file symbol Path of a table directory which has no missing columns.
// @return fileSymbols Table directories that columns were added to, in partition order.
addMissingCols:logged[`addMissingCols;0b] {[db:getFSym;tname:`s;goodTdir:getFSym]
    if[not `partOrMissing ~ getTableType[db;tname];
        fail[`ETABLETYPE] "addMissingCols is only applicable to partitioned tables"];
    tdirs: byPartition checkTablePathsExist buildTablePaths[db;tname] except goodTdir;
    check1MissingCols[goodTdir] each tdirs;
    tdirs where latestLast[add1MissingCols[goodTdir]; tdirs]
 };

// @brief Replace the enumerations against sym files in the flat tables of the database root by symbols.
// Foreign keys, keys and compression are kept. See checkFlatEnums.
// @param db string|symbol|file symbol Path to database root.
// @return fileSymbols Paths of the flat tables that were rewritten.
fixFlatEnums:logged[`fixFlatEnums;0b] {[db:getFSym]
    r: flatEnumCols db;
    s: distinct raze r`symfiles;
    if[count m: s where null symFileCount[db] each s;
        fail[`ENOTFOUND] "Sym file(s) not found: ", "," sv string m];
    syms: s!get each .Q.dd[db;] each s;
    paths: (`$()), distinct r`path;
    {[syms;f]
        t: get f;
        kc: keys t;
        t: deEnum[syms] each flip 0!t;
        (f, getCompParam f) set $[count kc; kc xkey flip t; flip t];
        logInfo "Replaced enumerations by symbols in ", 1_string f
     }[syms] each paths;
    paths
 };

// @brief Move the enumerated columns of a table to another sym file, in every partition.
// The columns are re-enumerated into the staging area while the table stays as it is, then the staged files are
// moved into place in one burst. If a move fails, every file already moved is put back, so the table stays on its
// old sym files. Hooks let the caller pause the writer, hold queries and make readers read the sym file.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name, splayed or partitioned.
// @param domain symbol Sym file to move the columns to. A new sym file is created, an existing one is extended.
// @param opt dict Optional parameters as a dictionary with keys:
//      - columns symbol|symbols Columns to move. Default: every column enumerated against a sym file.
//      - afterStage function Called once every partition is staged, for example to pause the writer.
//      - beforePublish function Called just before the moves, once the partitions written since staging are staged
//        too, for example to hold queries and make readers read the sym file.
//      - afterPublish function Called after the moves, or after a failure once beforePublish was called, for
//        example to release queries and switch the writer to the sym file.
//      Each hook gets a dictionary with keys db, tname, domain, columns and tdirs. afterPublish also gets status
//      (`ok or `failed) and error.
// @return fileSymbols Table directories whose columns were moved, in partition order.
moveDomain:logged[`moveDomain;1b] {[p]
    if[not count[p] in 3 4; fail[`EARGS] "three or four parameters must be passed to moveDomain"];
    (db:getFSym; tname:`s; domain:`s): 3#p;
    opt: moveDomainOpts p;
    tdirs: moveDomainCheck[db;tname;domain];
    part: not `splayed ~ getTableType[db;tname];
    id: newRunId[];
    ctx: ([db; part; id; domain; columns: (),opt`columns]);
    logInfo "Phase 1/3: staging ", string[count tdirs], " table director(ies)";
    st: stageDomain[ctx; tdirs];
    if[0=count st;
        logInfo "No column of ", string[tname], " to move to ", string domain;
        :`$()];
    info: ([db; tname; domain; columns: distinct raze value[st]`columns; tdirs: key st]);
    / every failure from here on removes the staging area; the sym file keeps the symbols added to it, which is harmless
    cleanup: {[ctx;tdirs] {[ctx;tdirs;a] removeAux[auxPath[a;ctx`id;ctx`part] each tdirs; ctx`part]}[ctx;tdirs] each `staging`trash}[ctx];
    @[opt`afterStage; info; {[c;t;e] c t; 'e}[cleanup; key st]];
    logInfo "Phase 2/3: staging the table directories written or changed since";
    / a table directory staged again drops its earlier staging, which may name other columns
    ch: moveDomainChanged[db;tname;domain;st];
    st: (key[st] except ch)#st;
    st,: stageDomain[ctx; ch];
    info[`tdirs]: key st; info[`columns]: distinct raze value[st]`columns;
    / afterPublish runs once beforePublish was called, whether the moves succeed or not
    after: {[opt;info;status;e] @[opt`afterPublish; info, ([status; error: e]); {logError "afterPublish failed: ", x}]}[opt;info];
    r: @[{[opt;info] opt[`beforePublish] info; ""}[opt]; info; {x}];
    if[0=count r; r: @[{[db;tname;domain;st] if[count c: moveDomainChanged[db;tname;domain;st];
        fail[`ECHANGED] "Changed after staging: ", (", " sv 1_' string c), ". Pause the writer in afterStage"]; ""}[db;tname;domain]; st; {x}]];
    if[0=count r;
        logInfo "Phase 3/3: moving ", string[count st], " table director(ies) into place";
        r: publishDomain[ctx; st]];
    if[count r;
        after[`failed; r];
        / after a failed rollback, the trash holds the only copy of the old files
        $[r like "*rollback failed*"; removeAux[auxPath[`staging;id;part] each key st; part]; cleanup key st];
        'r];
    cleanup key st;
    after[`ok; ""];
    byPartition key st
 };

// @brief Options of moveDomain, with the defaults filled in. Signals EARGS for an unknown option or a hook that is
// not a function.
moveDomainOpts:{[p]
    opt: ([columns: `$(); afterStage: {[x]}; beforePublish: {[x]}; afterPublish: {[x]}]);
    if[4=count p;
        if[not 99h ~ type p 3; fail[`EARGS] "The options of moveDomain must be a dictionary"];
        if[count u: key[p 3] except key opt; fail[`EARGS] "Unknown option(s): ", "," sv string u];
        opt,: p 3];
    if[not all 100h <= type each opt h: `afterStage`beforePublish`afterPublish;
        fail[`EARGS] "Hooks must be functions: ", "," sv string h where not 100h <= type each opt h];
    opt
 };

// @brief Check the parameters of moveDomain. The checks that plan reports as conflicts.
// @return fileSymbols Table directories of the table.
moveDomainCheck:{[db:`s;tname:`s;domain:`s]
    t: getTableType[db;tname];
    if[t ~ `flat; fail[`ETABLETYPE] "moveDomain applies to splayed and partitioned tables, ", string[tname], " is flat. See fixFlatEnums"];
    if[not isValidName domain; fail[`ENAME] "Invalid name: ", string domain];
    / a sym file named like a partitioned table would make it a flat table
    if[domain in dbTables db; fail[`EEXIST] "A table is named ", string[domain], ", a sym file cannot have the same name"];
    if[not ()~key f: .Q.dd[db;domain];
        if[not domain in symFiles db; fail[`ETYPE] "Not a sym file: ", string domain];
        if[count -21!f; fail[`EDOMAIN] "Sym file ", string[domain], " is compressed and cannot be extended"]];
    byPartition $[t ~ `splayed; enlist .Q.dd[db;tname]; existingTablePaths[db;tname]]
 };

// @brief Table directories that were written or changed since they were staged, or are new.
// @param st dict Staged table directories mapped to their staged columns and file signatures, from stageDomain.
moveDomainChanged:{[db;tname;domain;st]
    tdirs: moveDomainCheck[db;tname;domain];
    / a staged table directory changed if a file of a staged column changed
    changed: k where {[tdir;s] not s[`sig] ~ colSigs[tdir;s`columns]}'[k: key st; value st];
    tdirs inter distinct changed, tdirs except key st
 };

// @brief Size and modification time of the files of columns.
// @return list One (size; time) list per file of each column.
colSigs:{[tdir;cnames]
    f: raze {[tdir;c] .Q.dd[tdir;] each colFiles[tdir;c]}[tdir] each cnames;
    {(first osCheck["Cannot get size of ",1_string x] os.fsize x; first osCheck["Cannot get time of ",1_string x] os.fmtime x)} each f
 };

// @brief Re-enumerate the columns of table directories into the staging area. The sym file is extended on the main
// thread first, with the symbols of every column, so that the threads only look them up.
// @param ctx dict db, part, id, domain and columns (the columns to move, empty for all).
// @param tdirs fileSymbols Table directories.
// @return dict Table directories with columns to move, mapped to dictionaries with keys columns (the staged columns)
//      and sig (the signature of their files before they were read).
stageDomain:{[ctx;tdirs]
    if[0=count tdirs; :(`$())!()];
    db: ctx`db;
    sf: symFiles db;
    / tables in the root are the domains of foreign keys
    fk: key[db] except sf;
    found: {[ctx;sf;fk;tdir] moveColsOf[ctx;sf;fk;tdir]}[ctx;sf;fk] peach tdirs;
    if[count ctx`columns;
        if[count m: ctx[`columns] except raze key each found; fail[`ENOTFOUND] "Column(s) not enumerated against a sym file: ", "," sv string m]];
    / a column already on the target sym file stays
    found: {[d;x] (where 0<count each x)#x: x except\: d}[ctx`domain] each found;
    tdirs@:k: where 0<count each found;
    found@:k;
    if[0=count tdirs; :(`$())!()];
    / sigs first: a write after this point is found by moveDomainChanged
    sigs: colSigs'[tdirs; key each found];
    old: distinct raze raze value each found;
    if[count m: old except sf; fail[`ENOTFOUND] "Sym file(s) not found: ", "," sv string m];
    syms: old!get each .Q.dd[db;] each old;
    work: flip (tdirs; key each found);
    new: distinct raze {[syms;x] distinct raze {[syms;tdir;c] symsOf deEnum[syms] get tdir,c}[syms;x 0] each x 1}[syms] peach work;
    new@:where not null new;
    .Q.dd[db;ctx`domain]?new;
    s: get .Q.dd[db;ctx`domain];
    / the sym file holds every symbol now, so peach threads only look them up
    {[ctx;syms;s;x] stage1Domain[ctx;syms;s;x 0] each x 1}[ctx;syms;s] peach work;
    tdirs!{[c;s] ([columns: c; sig: s])}'[key each found; sigs]
 };

// @brief Enumerated columns of a table directory, simple or nested, and the sym files they are enumerated against.
// Foreign keys are left out.
// @return dict Column names mapped to the sym files they are enumerated against.
moveColsOf:{[ctx;sf;fk;tdir]
    c: getColNames tdir;
    if[count ctx`columns; c: c inter ctx`columns];
    d: c!{[tdir;c] allDomains get tdir,c}[tdir] each c;
    d: d except\: fk;
    (where 0<count each d)#d
 };

// @brief Distinct symbols of a column, simple or nested to any depth.
symsOf:{[x]
    t: type x;
    if[11h=abs t; :distinct (),x];
    if[t in 0 77h; :distinct raze .z.s each x];
    `$()
 };

// @brief Enumerate the symbols of a column, simple or nested to any depth, against a domain by its loaded content.
// Every symbol must be in s. The null symbol gets the null index.
// @param d symbol Domain name.
// @param s symbols Content of the domain.
// @param x any Column data, or an item of a nested column.
enumSyms:{[d;s;x]
    t: type x;
    if[-11h=t; :d!$[null x; 0N; s?x]];
    if[11h=t; i: s?x; i[where null x]: 0N; :d!i];
    if[t in 0 77h; :.z.s[d;s] each x];
    x
 };

// @brief Re-enumerate one column of a table directory into the staging area. Its attribute and compression are kept.
stage1Domain:{[ctx;syms;s;tdir;cname]
    c: get tdir,cname;
    v: (attr c)#enumSyms[ctx`domain;s] deEnum[syms] c;
    stage: auxPath[`staging;ctx`id;ctx`part;tdir];
    if[not pathExists stage; mkdir stage];
    (.Q.dd[stage;cname], getCompParam .Q.dd[tdir;cname]) set v;
    logDebug "Staged ", string[cname], " of ", 1_string tdir;
 };

// @brief Move the staged columns into place in one burst. The old files are hard-linked into the trash area first,
// and if a step fails, every step already done is undone.
// @return string Empty on success, the error otherwise.
publishDomain:{[ctx;st]
    pairs: raze {[t;c] t,/:c}'[key st; value[st]`columns];
    / steps: (op; tdir; stage; trash; file)
    steps: raze {[ctx;pr]
        (tdir;c): pr;
        stage: auxPath[`staging;ctx`id;ctx`part;tdir];
        trash: auxPath[`trash;ctx`id;ctx`part;tdir];
        old: colFiles[tdir;c];
        new: colFiles[stage;c];
        (enlist[(`link;tdir;stage;trash;c)], (`move;tdir;stage;trash),/:reverse new), (`delete;tdir;stage;trash),/:old except new
     }[ctx] each pairs;
    / the old files of a column, to know if a moved file replaced one
    olds: pairs!{colFiles . x} each pairs;
    i: 0; e: "";
    while[(i<count steps) and 0=count e;
        e: @[{[olds;step] doStep[olds;step]; ""}[olds]; steps i; {x}];
        if[0=count e; i+: 1]];
    if[0=count e; :""];
    logError "Moving back the files already moved, after: ", e;
    r: @[{[olds;done] undoStep[olds] each reverse done; ""}[olds]; i#steps; {x}];
    / e has its own error code
    $[count r; e, "; rollback failed: ", r, ". The old files are in dbmaint.trash$"; e]
 };

// @brief One step of publishDomain. link hard-links the old files of a column into the trash area (f is then the
// column name), move moves a staged file into place, delete deletes an old file that the new data does not have.
doStep:{[olds;step]
    (op;tdir;stage;trash;f): step;
    if[op ~ `link;
        if[not pathExists trash; mkdir trash];
        {[tdir;trash;f] link[.Q.dd[tdir;f]; .Q.dd[trash;f]]}[tdir;trash] each olds (tdir;f);
        :(::)];
    if[op ~ `move; :replace[.Q.dd[stage;f]; .Q.dd[tdir;f]]];
    hdel .Q.dd[tdir;f];
 };

// @brief Undo one step of publishDomain: put back the old file, or delete a file that the old column did not have.
undoStep:{[olds;step]
    (op;tdir;stage;trash;f): step;
    if[op ~ `link; :(::)];
    old: olds (tdir; `$first "#" vs string f);
    $[f in old; replace[.Q.dd[trash;f]; .Q.dd[tdir;f]]; hdel .Q.dd[tdir;f]];
 };


// @brief List all column names of the given table.
// @param db string|symbol|file symbol Path to database root.
// @param tname symbol Table name.
// @return symbols Column names.
listCols:{[db:getFSym;tname:`s]
    t: getTableType[db;tname];
    if[t ~`flat; :cols get db, tname];
    getColNames $[t ~ `splayed; .Q.dd[db;tname]; last checkTablePathsExist enlist last byPartition buildTablePaths[db;tname]]
  };

// @brief Basic statistics of the sym files (enumeration domains) of a database.
// Reads the columns of every flat and splayed table in the database root and every table in every partition.
// Columns can be enumerated against different sym files, see .Q.ens.
// @param db string|symbol|file symbol Path to database root.
// @param symfiles symbol|symbols Optional: names of the sym files to restrict to.
// @return table One row per sym file with columns symfile (name of the sym file), total (count of the sym file),
//      used (number of its symbols that enumerated columns refer to) and ratio (used divided by total).
symStats:('[{[p]
    if[not count[p] in 1 2; fail[`EARGS] "one or two parameters must be passed to symStats"];
    db: getFSym first p;
    if[()~key db; fail[`ENOTFOUND] "kdb+ object not found at: ", 1_string db];
    idx: enumIdxDb db;
    sf: $[2=count p; distinct (),p 1; asc key idx];
    total: symFileCount[db] each sf;
    if[2=count p;
        if[count m: sf where null total; fail[`ENOTFOUND] "Sym file(s) not found: ", "," sv string m];
        if[count m: sf where -1=total; fail[`ETYPE] "Not a sym file: ", "," sv string m]];
    / domains that are not symbol lists are tables of foreign keys
    sf@:k: where not -1=total;
    total@:k;
    used: {[idx;s] count idx s}[idx] each sf;
    ([] symfile: sf; total; used; ratio: used % total)
 };enlist]);

// @brief Number of symbols in a sym file.
// @param db fileSymbol Path to database root.
// @param s symbol Name of the sym file.
// @return long Count of the sym file, null if it does not exist, -1 if it is not a symbol list.
symFileCount:{[db:`s;s:`s]
    if[()~key f: .Q.dd[db;s]; :0N];
    if[not f~key f; :-1];
    $[11h=type v: get f; count v; -1]
 };

// @brief Distinct indexes into the sym files that the enumerated columns of a database refer to.
// @param db fileSymbol Path to database root.
// @return dict Sym file names mapped to the distinct indexes.
enumIdxDb:{[db:`s]
    root: rootPaths db;
    isDir: {not x~key x} each root;
    tdirs: (root where isDir), raze {[part] .Q.dd[part;] each key part} each partitionPaths db;
    tdirs@:where {`.d in key x} each tdirs;
    r: {[tdir] enumIdx each get each .Q.dd[tdir;] each getColNames tdir} peach tdirs;
    flat: {[f] t: @[get;f;{::}]; $[.Q.qt t; enumIdx each value flip 0!t; ()]} each root where not isDir;
    mergeIdx raze r, flat
 };

// @brief Paths of the objects in the database root: flat tables, splayed tables and sym files.
// Partitions, par.txt and $-suffixed directories are left out.
// @param db fileSymbol Path to database root.
// @return fileSymbols
rootPaths:{[db:`s]
    e: key[db] except `par.txt;
    e@:where not (e like "*$") or e like "[0-9]*";
    .Q.dd[db;] each e
 };

// @brief Columns of the flat tables in the database root that are enumerated against a sym file.
// Foreign keys, enumerated against a table, are left out.
// @param db fileSymbol Path to database root.
// @return table Columns path (the flat table file), tname, cname and symfiles (the sym files the column is enumerated against).
flatEnumCols:{[db:`s]
    files: f where {x~key x} each f: rootPaths db;
    r: raze {[f]
        t: @[get;f;{::}];
        if[not .Q.qt t; :()];
        d: key each enumIdx each flip 0!t;
        {[f;c;s] (f; last ` vs f; c; s)}[f]'[where 0<count each d; d where 0<count each d]
     } each files;
    r: flip `path`tname`cname`symfiles!$[count r; flip r; 4#enlist ()];
    s: distinct raze r`symfiles;
    keep: s where -1<>symFileCount[db] each s;
    r: update symfiles: symfiles inter\: keep from r;
    select from r where 0<count each symfiles
 };

// @brief Replace the enumerations against sym files by symbols, in a column simple or nested to any depth.
// Enumerations against other domains, i.e. foreign keys, are kept.
// @param syms dict Sym file names mapped to their symbols.
// @param x any Column data, or an item of a nested column.
deEnum:{[syms;x]
    t: type x;
    if[abs[t] within 20 76; :$[(k: key x) in key syms; syms[k] `long$x; x]];
    if[t in 0 77h; :.z.s[syms] each x];
    x
 };

// @brief Replace the enumerations against symbol lists by symbols, in a column simple or nested to any depth.
// Unlike deEnum, the domains are the variables the data was enumerated against in memory.
// Enumerations against tables, i.e. foreign keys, are kept.
// @param x any Column data, an item of a nested column, or an atom.
symValues:{[x]
    t: type x;
    if[abs[t] within 20 76; :$[11h=type domainOf key x; value x; x]];
    if[t in 0 77h; :.z.s each x];
    x
 };

// @brief Value of an enumeration domain in memory. Like q, it looks a name without a namespace up in the root
// namespace, not in the current one.
// @param d symbol Domain name.
// @return any The domain, 0 if it is not defined.
domainOf:{[d]
    $["."=first string d; @[get;d;{0}]; d in key `.; get[`.] d; 0]
 };

// @brief Replace the enumerations against symbol lists in the columns of a table by symbols. Keys are kept.
// @param t table
symValuesTab:{[t]
    kc: keys t;
    t: flip symValues each flip 0!t;
    $[count kc; kc xkey t; t]
 };

// @brief True if .Q.ens would enumerate a column: a symbol vector or a list of symbol vectors.
isSymCol:{[c] $[11h=type first c; all 11h=type each c; 11h=type c]};

// @brief Names of the sym files in the database root, i.e. the files that hold a symbol list.
// Only the first bytes of each file are read, so flat tables are not loaded.
// @param db fileSymbol Path to database root.
// @return symbols
symFiles:{[db:`s]
    f: f where {x~key x} each f: rootPaths db;
    (`$()), {last ` vs x} each f where {0xff010b ~ @[read1;(x;0;3);{0x}]} each f
 };

// @brief Domains a column is enumerated against, reading every item of a nested column, at any depth.
// @param c any Column data.
// @return symbols Domain names, including tables of foreign keys.
allDomains:{[c]
    t: type c;
    if[abs[t] within 20 76; :enlist key c];
    if[(not t in 0 77h) or 0=count c; :`$()];
    / raze joins enumerations against different domains into symbols
    if[(type r: raze c) within 20 76; :enlist key r];
    if[not type[r] in 0 11h; :`$()];
    distinct raze .z.s each c
 };

// @brief Sym files that the columns of a splayed table directory are enumerated against.
// Nested columns are read whole, so that items enumerated against another sym file are found.
// @param db fileSymbol Path to database root.
// @param tdir fileSymbol Table directory.
// @return symbols
tabDomains:{[db:`s;tdir:`s]
    d: distinct raze allDomains each get each .Q.dd[tdir;] each getColNames tdir;
    d inter symFiles db
 };

// @brief Choose the sym file that addTab and addCol enumerate symbols against.
// A given domain is used, unless the table is enumerated against other sym files. Otherwise the sym file of the table
// is used if it has one, and sym if the database has a sym file named sym or no sym file at all.
// With domaincheck 0b nothing fails: a given domain is used, then the only sym file of the table, then sym.
// @param db fileSymbol Path to database root.
// @param opt dict Optional parameters of addTab or addCol. A null domain means no domain was given.
// @param tdoms symbols Sym files the columns of the table are enumerated against, empty for a new table.
// @return symbol Name of the sym file.
pickDomain:{[db:`s;opt;tdoms]
    d: opt`domain;
    chk: opt`domaincheck;
    if[not null d;
        if[chk and (0<count tdoms) and not d in tdoms;
            fail[`EDOMAIN] "Table is enumerated against ", (", " sv string tdoms), ", not ", string[d], ". Set domaincheck to 0b to use ", string d];
        :d];
    if[1=count tdoms; :first tdoms];
    if[not chk; :`sym];
    if[1<count tdoms;
        fail[`EDOMAIN] "Table is enumerated against several sym files: ", (", " sv string tdoms), ". Pass a domain or set domaincheck to 0b"];
    s: symFiles db;
    if[(0=count s) or `sym in s; :`sym];
    fail[`EDOMAIN] "No sym file named sym, pass a domain or set domaincheck to 0b. Sym files found: ", ", " sv string s
 };

// @brief Distinct indexes of an enumerated column, simple or nested to any depth.
// Null enumerations are not counted.
// @param c any Column data, or an item of a nested column.
// @return dict Sym file names mapped to the distinct indexes, empty if c holds no enumeration.
enumIdx:{[c]
    t: type c;
    if[abs[t] within 20 76; :enlist[key c]!enlist nonNullIdx distinct (),c];
    if[(not t in 0 77h) or 0=count c; :()!()];
    if[(type r: raze c) within 20 76; :enlist[key r]!enlist nonNullIdx distinct r];
    / items enumerated against different sym files, enumerated atoms, or lists nested deeper
    ts: type each c;
    e: c where abs[ts] within 20 76;
    g: group key each e;
    d: key[g]!{nonNullIdx distinct raze (),/:x} each e value g;
    mergeIdx (d; .z.s raze c where ts in 0 77h)
 };

// @brief Indexes of an enumeration without the nulls.
// @param e enum Enumeration vector.
// @return longs
nonNullIdx:{[e] i where not null i: `long$e};

// @brief Merge dictionaries of sym file names mapped to indexes.
// @param ds dicts Dictionaries returned by enumIdx.
// @return dict
mergeIdx:{[ds]
    k: raze key each ds;
    v: raze value each ds;
    if[0=count k; :()!()];
    g: group k;
    key[g]!{distinct raze x} each v value g
 };

// @brief Preflight an operation without changing anything: list the paths it would change, in execution order,
// and the conflicts that would make it fail.
// @param op symbol Name of the function: addTab, delTab, renameTab, copyTab, reorderCols, addCol, delCol, renameCol,
//      copyCol, fnCol, castCol, setAttr, rmAttr or addMissingCols.
// @param args list The parameters you would pass to that function.
// @return table One row per table path with columns step (execution order), path, action, status
//      (`ok, `warning or `conflict) and detail. For a conflict, detail is the error the operation would signal.
//      A warning is a problem of the table that the operation does not check, for example column files that .d does not list.
plan:{[op:`s;args]
    args,:();
    if[not op in planOps; fail[`EARGS] "Unknown operation ", string op];
    ar: planArity op;
    if[not count[args] within ar; :planFail "EARGS: Wrong number of parameters for ", string op];
    if[op ~ `fixFlatEnums; :planFixFlatEnums getFSym args 0];
    db: getFSym args 0;
    tname: args 1;
    t: getTableType[db;tname];
    path: .Q.dd[db;tname];
    di: $[op ~ `rmAttr; 3; op in `fnCol`castCol`setAttr; 4; 0N];
    dates: $[(not null di) and di<count args; enlist args di; ()];
    top: $[op ~ `addTab; args[3] in `flat`splayed; not t ~ `partOrMissing];
    g: planGlobal[op;args;t;count dates];
    if[count g; :planFail g];
    tdirs: $[top; enlist path; .[buildTablePaths;(db;tname),dates;{x}]];
    if[10h ~ type tdirs; :planFail tdirs];
    if[0=count tdirs; :planFail "ENOTFOUND: No partitions found for table ", string tname];
    if[op ~ `addMissingCols;
        tdirs: tdirs except getFSym args 2;
        if[0=count tdirs; :planTable enlist (1;getFSym args 2;"nothing to do: the reference is the only partition";`ok;"")]];
    / moveDomain leaves out the partitions without the table, which checkTabExistence reports
    if[op ~ `moveDomain; tdirs@:where {not ()~key x} each tdirs];
    if[not top; tdirs: $[op in `delTab`delCol; reverse; ::] byPartition tdirs];
    dom: planDomain[op;args;t;tdirs];
    if[10h ~ type dom; :planFail dom];
    r: {[op;args;t;tdir] @[planChk[op;args;t;];tdir;{("conflict";"ERROR: ",x)}]}[op;args;t] each tdirs;
    if[not null dom;
        r: {[n;x] $[("ok" ~ x 0) and 0=count x 1; (x 0;n); x]}["enumerates symbols against ", string dom] each r];
    act: $[op ~ `addTab; $[`flat ~ args 3; "write the file"; planAction op];
        top and `flat ~ t; $[op ~ `delTab; "delete the file"; op in `renameTab`copyTab; planAction op; "rewrite the file"];
        planAction op];
    planTable flip (1+til count tdirs; tdirs; count[tdirs]#enlist act; `$first each r; last each r)
 };

planOps: `addTab`delTab`renameTab`copyTab`reorderCols`addCol`delCol`renameCol`copyCol`fnCol`castCol`setAttr`rmAttr`addMissingCols`fixFlatEnums`moveDomain;
planArity: planOps!(4 5;2 2;3 3;3 3;3 3;4 5;3 3;4 4;4 4;4 5;4 5;4 5;3 4;3 3;1 1;3 4);
planAction: planOps!(
    "write the new table, then move it into place";
    "move to the trash, then delete";
    "rename the table directory";
    "copy to a staging directory, then move into place";
    "replace .d";
    "write the column file(s), then replace .d";
    "remove the column from .d, then delete its column file(s)";
    "link the new name, rename in .d, delete the old name";
    "copy the column file(s), then replace .d";
    "rewrite the column file"; "rewrite the column file"; "rewrite the column file"; "rewrite the column file";
    "write the missing column files, then replace .d";
    "rewrite the file with the enumerations replaced by symbols";
    "re-enumerate into the staging directory, then move into place with the other table directories");

planTable:{[rows] flip `step`path`action`status`detail!flip rows};
planFail:{[msg] planTable enlist (1;`;"check parameters";`conflict;msg)};

// @brief Preflight of fixFlatEnums: one row per flat table it would rewrite, with its enumerated columns.
// @param db fileSymbol Path to database root.
planFixFlatEnums:{[db]
    r: flatEnumCols db;
    if[0=count r; :planTable enlist (1;db;"nothing to do: no flat table has an enumerated column";`ok;"")];
    paths: distinct r`path;
    m: s where null symFileCount[db] each s: distinct raze r`symfiles;
    det: $[count m;
        count[paths]#enlist "ENOTFOUND: Sym file(s) not found: ", "," sv string m;
        {[r;p] "columns ", "," sv string r[`cname] where r[`path]=p}[r] each paths];
    planTable flip (1+til count paths; paths; count[paths]#enlist planAction`fixFlatEnums; count[paths]#$[count m;`conflict;`ok]; det)
 };

// @brief Conflicts of an operation that do not depend on the table directory.
// Parameter and table type checks that the operation makes before it looks at the table.
planGlobal:{[op;args;t;nd]
    if[nd and not t ~ `partOrMissing; :"ETABLETYPE: A date selector only applies to partitioned tables"];
    if[(op ~ `addMissingCols) and not t ~ `partOrMissing; :"ETABLETYPE: addMissingCols is only applicable to partitioned tables"];
    if[op ~ `addTab;
        if[not isValidName args 1; :"ENAME: Invalid name: ", string args 1];
        if[not args[3] in `flat`splayed`partitioned; :"ETABLETYPE: Table type must be flat, splayed or partitioned, not ", string args 3]];
    if[op ~ `fnCol;
        e: .[{fnColInputs[x;y]; ""}; (args 2; args 3); {x}];
        if[count e; :e]];
    if[op in `renameTab`copyTab`addCol; n: args 2];
    if[op in `renameCol`copyCol; n: args 3];
    if[op in `renameTab`copyTab`renameCol`copyCol`addCol;
        if[not isValidName n; :"ENAME: Invalid name: ", string n]];
    if[op in `renameTab`copyTab;
        if[args[1] ~ args 2; :"ESAME: Target table name must be different from source table name"]];
    if[op in `renameCol`copyCol;
        if[args[2] ~ args 3; :"ESAME: New column name must be different from old column name"]];
    if[op ~ `moveDomain;
        :.[{[p;db;tname;domain] moveDomainOpts p; moveDomainCheck[db;tname;domain]; ""}; (args; getFSym args 0; args 1; args 2); {x}]];
    ""
 };

// @brief Sym file that addTab or addCol would enumerate symbols against, chosen with the same checks as the operation.
// @return symbol|string The sym file, null if the operation enumerates nothing, or the EDOMAIN error the operation would signal.
planDomain:{[op;args;t;tdirs]
    if[not op in `addTab`addCol; :`];
    r: .[{[op;args;t;tdirs]
        opt: ([domain:`; domaincheck:1b]), $[5=count args; args 4; ()!()];
        db: getFSym args 0;
        if[op ~ `addTab;
            :$[(`flat ~ args 3) or not any isSymCol each flip 0!symValuesTab args 2; `; pickDomain[db;opt;`$()]]];
        $[(`flat ~ t) or not 11h=abs type symValues args 3; `; pickDomain[db;opt;tabDomains[db;last byPartition tdirs]]]
        }; (op;args;t;tdirs); {x}];
    / other errors are reported by planChk or by the operation itself
    $[10h ~ type r; $[r like "EDOMAIN: *"; r; `]; r]
 };

// @brief Conflicts of an operation in one table directory, found with the same checks as the operation.
// @return list (status string; detail string). Status is "ok", "warning" or "conflict".
planChk:{[op;args;t;tdir]
    exists: not ()~key tdir;
    if[op ~ `addTab;
        e: .[{[a;b;c] addTabPaths[a;b;c]; ""}; (getFSym args 0; args 1; args 3); {x}];
        :$[count e; ("conflict";e); ("ok";"")]];
    if[not exists; :("conflict"; "ENOTFOUND: kdb+ object not found at: ", 1_string tdir)];
    if[op in `renameTab`copyTab;
        n: sibling[args 2;tdir];
        :$[not ()~key n; ("conflict"; "EEXIST: kdb+ object found at: ", 1_string n); ("ok";"")]];
    if[op ~ `delTab; :("ok";"")];
    flat: `flat ~ t;
    h: $[flat; ""; @[{check1ColFiles x; ""}; tdir; {x}]];
    r: planChkCols[op;args;flat;tdir];
    $[count r; ("conflict";r); count h; ("warning";h); ("ok"; planNote[op;args;flat;tdir])]
 };

planChkCols:{[op;args;flat;tdir]
    if[op ~ `addMissingCols;
        e: @[{check1MissingCols[x;y]; ""}[getFSym args 2]; tdir; {x}];
        if[count e; :e]];
    if[(not flat) and op in `addCol`delCol`renameCol`copyCol`reorderCols;
        e: @[{checkTablePathsExist enlist .Q.dd[x;`.d]; ""}; tdir; {x}];
        if[count e; :e]];
    c: $[flat; cols get tdir; @[{get x,`.d}; tdir; {`$()}]];
    has: {[flat;tdir;c;k] $[flat; k in c; k in key tdir]}[flat;tdir;c];
    if[op in `fnCol`castCol`setAttr`rmAttr`delCol`renameCol`copyCol;
        k: args 2;
        ks: distinct k, $[op ~ `fnCol; fnColInputs[k;args 3] 1; ()];
        / fnCol, castCol, setAttr and rmAttr also need the columns listed in .d, like the operations themselves
        if[count m: ks where not (has each ks) and flat or (not op in `fnCol`castCol`setAttr`rmAttr) or ks in c;
            :"ENOTFOUND: Column ", string[first m], " does not exist in ", 1_string tdir];
        if[(op ~ `delCol) and 1=count c; :"ELASTCOL: Cannot delete the only column ", string[k], " of ", 1_string tdir];
        if[op in `renameCol`copyCol;
            if[has args 3; :"EEXIST: Column ", string[args 3], " exists in ", 1_string tdir]]];
    if[op ~ `addCol;
        if[has args 2; :"EEXIST: Column ", string[args 2], " already exists in ", 1_string tdir]];
    if[op ~ `reorderCols; :@[{verifyReorderCols[x;y]; ""}[(),args 2]; c; {x}]];
    ""
 };

planNote:{[op;args;flat;tdir]
    if[op ~ `addMissingCols; m: getColNames[getFSym args 2] except getColNames tdir; :$[count m; "adds ", "," sv string m; "nothing to add"]];
    if[op ~ `moveDomain; m: planMoveCols[args;tdir]; :$[count m; "moves ", ("," sv string m), " to ", string args 2; "nothing to move"]];
    ""
 };

// @brief Columns of a table directory that moveDomain would move, from the type of each column file, or of the
// first item of a nested column. moveDomain itself reads every item.
planMoveCols:{[args;tdir]
    db: getFSym args 0;
    c: getColNames tdir;
    if[(4=count args) and 99h ~ type args 3; if[`columns in key args 3; c: c inter (),args[3]`columns]];
    sf: symFiles db;
    c where {[sf;d;tdir;c] 0<count firstDomain[get tdir,c] inter sf except d}[sf;args 2;tdir] each c
 };

export:([
    checkTabExistence; checkColFiles; checkDotDEquality; checkFlatEnums; checkEnumDomains; checkHealth;
    addTab; delTab; renameTab; copyTab; reorderCols;
    addCol; delCol; renameCol; copyCol;
    fnCol; castCol; setAttr; rmAttr;
    addMissingCols; fixFlatEnums; moveDomain; listCols; symStats;
    plan; setLogger; getLogger
 ]);

getTableType:{[db:getFSym;tname:`s]
  if[tname in key db;
    :$[p~key p:.Q.dd[db;tname]; `flat; `splayed]];
  `partOrMissing
 };

// @brief Creates a file symbol from string, symbol or file symbol.
getFSym:{[path]
 hsym $[10h~type path;`$;] path
 };

// @brief Check a table directory if .d matches column file list,
// i.e. table directory is not missing any column files
// and does not have unknown column files.
// @param tdir fileSymbol Table directory.
check1ColFiles:{[tdir:`s]
    l1: get tdir, `.d;
    l2: (key tdir) except `.d;
    missing: l1 except l2;
    if[count missing; fail[`ECOLFILES] "Missing column file(s): ","," sv string missing];

    unknown: l2 except l1;
    notlistcol: unknown where not unknown like "*#";
    if[count notlistcol; fail[`ECOLFILES] "Unknown column file(s): ","," sv string notlistcol];
    listcol: unknown where unknown like "*#";
    / a nested column c has a c# file and can have a c## file
    unknown: (`$first each "#" vs/: string listcol) except l1;
    if[count unknown; fail[`ECOLFILES] "Unknown column file(s): ","," sv string unknown]
 }

// @brief Check whether a given name is valid (adheres to proper naming rules).
// @param name symbol Name to check.
// @return bool 1b if valid, 0b otherwise.
isValidName:{[name:`s] (name=.Q.id name) and not name in .Q.res,key`.q};

// @brief Check whether a given name is valid (adheres to proper naming rules). Signal error if not.
// @param name symbol Name to validate.
getName:{[name:`s] if[not isValidName name; fail[`ENAME] "Invalid name: ",string name];name};

checkPathsCommon:{[code; paths; check; str]
    missing: ((), paths) where (check key@) each (), paths;
    if[count missing; fail[code] "kdb+ object", str," found at: ",", " sv 1_' string missing];
    paths};

checkTablePathsExist:checkPathsCommon[`ENOTFOUND;;{0=count x};" not"];
checkTablePathsNotExist:checkPathsCommon[`EEXIST;;{not ()~x};""];
checkColPathExist: {[colName] checkPathsCommon[`ENOTFOUND;; not in[colName;]@; " ", string[colName], " not"]}
checkColPathNotExist:  {[colName] checkPathsCommon[`EEXIST;;colName in; " ",string colName]}

// @brief Signal an error if a column file exists in a table directory.
// @param cname symbol Column name.
// @param tdir fileSymbol Table directory.
checkColNotInDir:{[cname:`s;tdir:`s]
    if[cname in key tdir;
        fail[`EEXIST] "Column ", (string cname), " exists in ", 1_string tdir];
 };

// @brief Build all paths to a table within a database.
// @param db fileSymbol Path to database root.
// @param tname symbol Table name.
// @param dates date[] Optional: list of dates to restrict to.
// @return fileSymbols List of paths to table within database.
buildTablePaths:('[{[p]
    r: buildTablePaths1 . p;
    if[0=count r; fail[`ENOTFOUND] "No partitions found for table ", string[p 1], " in ", 1_string first p];
    r};enlist]);
/ entries of par.txt that are not absolute are relative to the database root
segmentPath:{[db;s] hsym `$$["/"=first s; s; (1_string db),"/",s]};
buildTablePaths1:('[{[p]
    if[not count[p] in 2 3; fail[`EARGS] "two or three parameters must be passed to buildTablePaths"];
    (db:`s;tname:`s): 2#p;
    parts: partitionPaths db;
    if[3=count p; parts@:where (last each ` vs/: parts) in `$string p 2];
    .Q.dd[;tname] each parts
 };enlist]);

// @brief Paths of all partitions of a database, including those of the segments listed in par.txt.
// @param db fileSymbol Path to database root.
// @return fileSymbols Partition directories.
partitionPaths:{[db:`s]
    if[0=count files:key db; :`$()];
    if[any files like "par.txt"; :raze .z.s each segmentPath[db;] each segs where 0<count each segs: read0 .Q.dd[db;`par.txt]];
    files@:where files like "[0-9]*";
    files@:where not files like "*$"; / ignore directories ending with $
    .Q.dd[db;] each files
 };

// @brief Sort table directories by partition, most recent partition last.
// @param tdirs fileSymbols Table directories.
// @return fileSymbols Sorted table directories.
byPartition:{[tdirs]
    pnames: string {last ` vs first ` vs x} each tdirs;
    tdirs iasc $[all pnames like "*.*"; pnames; "J"$pnames]
 };

// @brief Apply an addition to table directories, the most recent partition last.
// @param fn function Unary function applied to each table directory.
// @param tdirs fileSymbols Table directories.
// @return list Results of fn, in the order of byPartition tdirs.
latestLast:{[fn;tdirs]
    tdirs: byPartition tdirs;
    / separate statements: q evaluates right to left, a single expression would run the last partition first
    r: fn peach -1_tdirs;
    r, $[count tdirs; enlist fn last tdirs; ()]
 };

// @brief Apply a removal to table directories, the most recent partition first.
// @param fn function Unary function applied to each table directory.
// @param tdirs fileSymbols Table directories.
// @return list Results of fn, in the order of byPartition tdirs.
latestFirst:{[fn;tdirs]
    tdirs: reverse byPartition tdirs;
    r: $[count tdirs; enlist fn first tdirs; ()];
    reverse r, fn peach 1_tdirs
 };

// @brief Path of a table with another name in the same directory.
// @param name symbol Table name.
// @param tdir fileSymbol Table directory or file.
sibling:{[name;tdir] .Q.dd[first ` vs tdir;name]};

isWindows:.z.o in`w32`w64;

// @brief Convert a file path to a correctly formatted OS string.
// @param path fileSymbol File path to convert.
// @return String Converted file path.
convertPath:{[path:`s]
    path:string path;
    if[isWindows; path[where"/"=path]:"\\"];
    (":"=first path)_ path
 };

// @brief Check the result of an os module file system function. Signal an error on failure.
// @param msg string Error message prefix.
// @param r list Result of an os module file system function.
// @return list Payload of the result.
osCheck:{[msg;r] if[`err ~ first r; fail[r 1] msg,": ",last r]; 1_r};

// @brief Run a command without a shell. Signal an error if it fails.
// @param cmd strings Program name and its parameters.
runCmd:{[cmd]
    r: os.proc.start[cmd;([stdin:`discard;stdout:`discard;stderr:`text])];
    if[0<>r`status; fail[`ECMD] "Command failed: ",(" " sv cmd),": ","\n" sv r`stderr];
 };

// @brief Check if a file or directory exists.
// @param path fileSymbol Path.
// @return boolean
pathExists:{[path:`s] first osCheck["Cannot check ",1_string path] os.pathexists path};

// @brief Create a directory, including all intervening directories.
// @param dir fileSymbol Directory to create.
mkdir:{[dir:`s]
    / another thread may create a shared parent directory at the same time and make os.mkdir fail with EEXIST
    r: os.mkdir dir;
    i: 0;
    while[(`EEXIST ~ r 1) and (i<3) and not pathExists dir; r: os.mkdir dir; i+: 1];
    osCheck["Cannot create directory ",1_string dir] r;
 };

// Maximum number of bytes read into memory at a time when copying a file.
copyChunk:67108864;

// @brief Copy the bytes of a file.
// os.read returns the stored bytes, not the decompressed data that read1 returns, so the copy keeps the compression of the file.
// @param src fileSymbol File to copy.
// @param dst fileSymbol Location to copy to.
copyFile:{[src:`s;dst:`s]
    n: first osCheck["Cannot get size of ",1_string src] os.fsize src;
    h: hopen dst;
    @[{[h;src;n] o:0; while[o<n; h os.read[src;o;m:copyChunk&n-o]; o+:m]}[h;src]; n; {[h;e] hclose h; 'e}[h]];
    hclose h;
 };

// @brief Copy a source file or directory to a destination that does not exist.
// @param src fileSymbol File or directory to copy.
// @param dst fileSymbol Location to copy to.
copy:{[src:`s;dst:`s]
    if[pathExists dst; fail[`EEXIST] "Cannot copy ", (1_string src), " to ", (1_string dst), ": destination exists"];
    if[()~k: key src; fail[`ENOTFOUND] "Cannot copy ", (1_string src), ": kdb+ object not found"];
    $[src ~ k;
        copyFile[src;dst];
        [mkdir dst; .z.s'[.Q.dd[src;] each k; .Q.dd[dst;] each k]]];
    logDebug "Copied ", (1_string src), " to ", 1_string dst;
 };

// @brief Move a source file or directory to a destination that does not exist.
// @param src fileSymbol File or directory to move.
// @param dst fileSymbol Location to move to.
rename:{[src:`s;dst:`s]
    if[pathExists dst; fail[`EEXIST] "Cannot move ", (1_string src), " to ", (1_string dst), ": destination exists"];
    runCmd $[isWindows; ("cmd";"/c";"move"); enlist "mv"],convertPath each src,dst;
    logDebug "Moved ", (1_string src), " to ", 1_string dst;
 };

// @brief Move a source file over a destination file. Within a file system the move is a rename, which is atomic:
// a reader sees either the old or the new file.
// @param src fileSymbol File to move.
// @param dst fileSymbol File to replace.
replace:{[src:`s;dst:`s]
    runCmd $[isWindows; ("cmd";"/c";"move";"/y"); ("mv";"-f")],convertPath each src,dst;
    logDebug "Moved ", (1_string src), " over ", 1_string dst;
 };

// @brief Create a hard link.
// @param src fileSymbol Existing file.
// @param dst fileSymbol New name of the file.
link:{[src:`s;dst:`s]
    osCheck["Cannot link ", (1_string dst), " to ", 1_string src] os.mkhlink[src;dst];
    logDebug "Linked ", (1_string dst), " to ", 1_string src;
 };

// @brief Recursively delete a file or directory. Symbolic links are deleted, not followed.
// @param path fileSymbol File or directory to delete.
rmrf:{[path:`s]
    if[not first osCheck["Cannot check ",1_string path] os.islink path;
        if[not path ~ f:key path; .z.s each .Q.dd[path;] each f]];
    hdel path;
 };

// @brief Generate a unique name for the staging and trash directories of a single call.
newRunId:{[] `$(string .z.p) except ".:"};

// @brief Path of a table directory inside the staging or trash area.
// The area is a $-suffixed directory in the root of the database (or segment) that holds the table,
// so the loader ignores it and a move to or from it stays on one filesystem.
// @param area symbol `staging or `trash.
// @param id symbol Run identifier.
// @param part boolean 1b if tdir is in a partition.
// @param tdir fileSymbol Table directory.
// @return fileSymbol Path in the area.
auxPath:{[area;id;part;tdir]
    (parent;tname): ` vs tdir;
    areaDir: `$"dbmaint.",string[area],"$";
    if[not part; :.Q.dd[parent;(areaDir;id;tname)]];
    (base;partition): ` vs parent;
    .Q.dd[base;(areaDir;id;partition;tname)]
 };

// @brief Remove the run directories that hold the given staging or trash paths, and the area if it became empty.
// @param paths fileSymbols Paths in the area, created by auxPath.
// @param part boolean 1b if the paths are of tables in partitions.
removeAux:{[paths;part]
    runDirs: distinct {[n;p] n {first ` vs x}/ p}[1+part] each paths;
    {if[pathExists x; rmrf x]; if[(pathExists a) and 0=count key a:first ` vs x; hdel a]} each runDirs;
 };

// @brief Get all column names from a splayed table.
// @param tdir fileSymbol Table directory.
// @return symbols Column names (empty if tdir does not exist).
getColNames:{[tdir:`s] $[count key .Q.dd[tdir;`.d]; get tdir,`.d; `$()]};

getCompParam:{[path:`s]
    compstat: -21!path;
    $[count compstat; compstat `logicalBlockSize`algorithm`zipLevel; 0 0 0i]
 };

// @brief Replace the column order file (.d) of a table directory.
// @param tdir fileSymbol Table directory.
// @param colNames symbols Column names.
setDotD:{[tdir:`s;colNames]
    .Q.dd[tdir;`.d] set (),colNames;
    logDebug "Wrote ", 1_string .Q.dd[tdir;`.d];
 };

// @brief Column files of a column in a table directory, including the # and ## files of nested columns.
// @param tdir fileSymbol Table directory.
// @param cname symbol Column name.
// @return symbols Names of the existing column files.
colFiles:{[tdir:`s;cname:`s] f where (f:cname,`$string[cname],/:("#";"##")) in key tdir};

// @param Add a single new table.
// The table is written to the staging area and moved into place in one rename.
// @param part boolean 1b if tdir is in a partition.
// @param id symbol Run identifier.
// @param compparam int[]|dict Compression parameter passed to `set`
// @param data table New table data, enumerated.
// @param tdir fileSymbol New table directory.
add1Tab:{[part;id;compparam;data;tdir:`s]
    logInfo "Processing ", 1_string tdir;
    stage: auxPath[`staging;id;part;tdir];
    (.Q.dd[stage;`], $[99h ~ type compparam;enlist;] compparam) set data;
    rename[stage;tdir];
    logInfo "Added table ", 1_string tdir;
 };

// @brief Move a table directory to the trash area.
// @param part boolean 1b if tdir is in a partition.
// @param id symbol Run identifier.
// @param tdir fileSymbol Table directory to delete.
trash1Tab:{[part;id;tdir:`s]
    logInfo "Processing ", 1_string tdir;
    dst: auxPath[`trash;id;part;tdir];
    mkdir first ` vs dst;
    rename[tdir;dst];
    logInfo "Removed table ", 1_string tdir;
 };

// @brief Rename a table in a single partition.
// @param new symbol New table name.
// @param tdir fileSymbol Path to current table within a partition.
rename1Tab:{[new:`s;tdir:`s]
    logInfo "Processing ", 1_string tdir;
    rename[tdir; dst:.Q.dd[first ` vs tdir;new]];
    logInfo "Renamed ", (1_string tdir), " to ", 1_string dst;
 };

// @brief Copy a table. The copy is made in the staging area and moved into place in one rename.
// @param part boolean 1b if src is in a partition.
// @param id symbol Run identifier.
// @param dst symbol New table name.
// @param src fileSymbol Path to the table to copy.
copy1Tab:{[part;id;dst:`s;src:`s]
    logInfo "Processing ", 1_string src;
    tgt: .Q.dd[first ` vs src;dst];
    stage: auxPath[`staging;id;part;tgt];
    mkdir first ` vs stage;
    copy[src;stage];
    rename[stage;tgt];
    logInfo "Copied ", (1_string src), " to ", 1_string tgt;
 };

// @brief Reorder the columns in a single database table.
// @param tdir fileSymbol Table directory.
// @param order symbols New ordering of the columns.
reorder1Cols:{[tdir:`s;order:`S]
    logInfo "Processing ", 1_string tdir;
    if[not all exists:order in colNames:get tdir,`.d;
        fail[`ENOTFOUND] "Unknown column(s): ","," sv string order where not exists
    ];
    setDotD[tdir; order,colNames except order];
    logInfo "Reordered columns of ", 1_string tdir;
 };

// @brief Write a column file filled with a default value.
// @param tdir fileSymbol Table directory.
// @param cname symbol Column name.
// @param len long Number of rows.
// @param default any Default value of the column.
// @param compparam int[] Compression parameter for the column.
writeCol:{[tdir:`s;cname:`s;len:`j;default;compparam:`I]
    (.Q.dd[tdir;cname], compparam) set len#enlist default;
    logDebug "Wrote ", 1_string .Q.dd[tdir;cname];
 };

// @brief Replace the data of a column. The column is written to the staging area, then its files are moved over the
// old ones, so a failed write leaves the column unchanged. The compression of the column is kept.
// A simple column is one file, replaced by one move, which is atomic within a file system. A nested column has two
// or three files, which cannot be replaced in one step: the old files are first hard-linked into the trash area,
// and if a step fails the files it already changed are put back, so the column is never left with files of the old
// and the new data.
// @param part boolean 1b if tdir is in a partition.
// @param id symbol Run identifier.
// @param tdir fileSymbol Table directory.
// @param cname symbol Column name.
// @param val list New data of the column.
replaceCol:{[part;id;tdir:`s;cname:`s;val]
    stage: auxPath[`staging;id;part;tdir];
    mkdir stage;
    (.Q.dd[stage;cname], getCompParam .Q.dd[tdir;cname]) set val;
    new: colFiles[stage;cname];
    old: colFiles[tdir;cname];
    if[(enlist cname) ~ distinct new,old; :replace[.Q.dd[stage;cname]; .Q.dd[tdir;cname]]];
    trash: auxPath[`trash;id;part;tdir];
    mkdir trash;
    {[tdir;trash;f] link[.Q.dd[tdir;f]; .Q.dd[trash;f]]}[tdir;trash] each old;
    / the # files are moved first; # files of the old column that the new data does not have are deleted last,
    / for example if a nested column became simple
    steps: (`move,/:reverse new), `delete,/:old except new;
    / steps run one at a time, so that the files already changed are known if one fails
    s: 0; e: "";
    while[(s<count steps) and 0=count e;
        e: @[{[stage;tdir;step]
            (op;f): step;
            $[op ~ `move; replace[.Q.dd[stage;f]; .Q.dd[tdir;f]]; [hdel .Q.dd[tdir;f]; logDebug "Deleted ", 1_string .Q.dd[tdir;f]]];
            ""}[stage;tdir]; steps s; {x}];
        if[0=count e; s+: 1]];
    if[count e;
        logError "Restoring the old files of ", string[cname], " in ", (1_string tdir), " after: ", e;
        changed: last each s#steps;
        {[tdir;trash;f] replace[.Q.dd[trash;f]; .Q.dd[tdir;f]]}[tdir;trash] each changed inter old;
        {[tdir;f] hdel .Q.dd[tdir;f]}[tdir] each changed except old;
        'e];
    {[trash;f] hdel .Q.dd[trash;f]}[trash] each old;
 };

// @brief Replace a flat table. The table is written to the staging area, then moved over the old file.
// The compression of the file is kept.
// @param id symbol Run identifier.
// @param f fileSymbol File of the flat table.
// @param t table New content.
replaceFlat:{[id;f:`s;t]
    stage: auxPath[`staging;id;0b;f];
    mkdir first ` vs stage;
    (stage, getCompParam f) set t;
    replace[stage;f];
 };

// @brief Add a column to a splayed table. The column file is written before .d lists it.
// @param tdir fileSymbol Table directory.
// @param cname symbol Column name.
// @param default any Default value of the column.
// @param compparam int[] Compression parameter for the column.
add1Col:{[tdir:`s;cname:`s;default;compparam:`I]
    logInfo "Processing ", 1_string tdir;
    colNames: get tdir,`.d;
    writeCol[tdir;cname;count get tdir,first colNames;default;compparam];
    setDotD[tdir; colNames,cname];
    logInfo "Added column ", string[cname], " to ", 1_string tdir;
 };

// @brief Delete the files of a column from a table directory, including the # and ## files of nested columns.
// @param cname symbol Name of column to be deleted.
// @param tdir fileSymbol Table directory.
del1ColFiles:{[cname:`s;tdir:`s]
    {[tdir;f] hdel .Q.dd[tdir;f]; logDebug "Deleted ", 1_string .Q.dd[tdir;f]}[tdir] each colFiles[tdir;cname];
    logInfo "Deleted column files of ", string[cname], " in ", 1_string tdir;
 };

// @brief Link the files of a column under a new name in a single table directory.
// @param old symbol Current column name.
// @param new symbol New column name.
// @param tdir fileSymbol Table directory.
link1Col:{[old:`s;new:`s;tdir:`s]
    {[tdir;old;new;f]
        link[.Q.dd[tdir;f]; .Q.dd[tdir;`$string[new],count[string old]_string f]]
     }[tdir;old;new] each colFiles[tdir;old];
    logInfo "Linked ", string[new], " to ", string[old], " in ", 1_string tdir;
 };

// @brief Copy the data from an existing column in a table to a new column.
// The column files are copied before .d lists the new column.
// @param tdir fileSymbol Table directory.
// @param srcCol symbol Column name whose data will be copied.
// @param dstCol symbol New column name that will be created.
copy1Col:{[tdir:`s;srcCol:`s;dstCol:`s]
    logInfo "Processing ", 1_string tdir;
    {[tdir;srcCol;dstCol;f]
        copy[.Q.dd[tdir;f]; .Q.dd[tdir;`$string[dstCol],count[string srcCol]_string f]]
     }[tdir;srcCol;dstCol] each colFiles[tdir;srcCol];
    setDotD[tdir; get[tdir,`.d],dstCol];
    logInfo "Copied column ", string[srcCol], " to ", string[dstCol], " in ", 1_string tdir;
 };


// @brief Signal an error if the result of a function is not a list with the count of the column.
// @param newVal any Result of the function.
// @param n long Count of the column.
// @param cname symbol Column name.
// @param loc string Table the column is in.
checkFnResult:{[newVal;n;cname;loc]
    if[not (type newVal) within 0 97; fail[`ELENGTH] "Function result for column ", string[cname], " in ", loc, " must be a list of ", string[n], " items"];
    if[n<>count newVal; fail[`ELENGTH] "Function result for column ", string[cname], " in ", loc, " must be a list of ", string[n], " items"];
 };

// @brief Apply a function to a single database table.
// Symbols in the result are enumerated against the sym file of the column in this table directory, see fnColDomain.
// @param db fileSymbol Path to database root.
// @param part boolean 1b if tdir is in a partition.
// @param id symbol Run identifier.
// @param en dict Sym files and loaded symbols from fnColEnum, empty to write symbols as they are.
// @param main boolean 1b on the main thread, which can extend the sym file.
// @param tdir fileSymbol Table directory.
// @param cname symbol Column name.
// @param f list From fnColInputs: the function and the columns it is applied to.
// @return boolean|symbol 1b if the column was rewritten, 0b if fn did not change it,
//      `retry if the result has symbols that only the main thread can add to the sym file.
fn1Col:{[db:`s;part;id;en;main;tdir:`s;cname:`s;f]
    logInfo "Processing ", 1_string tdir;
    oldAttr:attr oldVal:get tdir,cname;
    args: {[tdir;cname;oldVal;k] $[k ~ cname; oldVal; get tdir,k]}[tdir;cname;oldVal] each f 1;
    newAttr:attr newVal:f[0] . args;
    checkFnResult[newVal; count oldVal; cname; 1_string tdir];
    if[(0<count en) and isSymCol newVal;
        d: fnColDomain[en;oldVal;1_string tdir];
        if[(::) ~ newVal: enumResult[db;d;en`syms;main;newVal]; :`retry];
        if[not null newAttr; newVal: newAttr#newVal]];
    if[not $[oldAttr~newAttr;not oldVal~newVal;1b]; :0b];
    replaceCol[part;id;tdir;cname;newVal];
    logInfo "Updated column ", string[cname], " in ", 1_string tdir;
    1b
 };

// @brief What fnCol needs to enumerate symbols in the results, prepared on the main thread.
// The sym files that the column is enumerated against in the table directories are loaded, and the fallback if the
// column is not enumerated in some of them, so that peach threads can enumerate against them without extending them.
// @param db fileSymbol Path to database root.
// @param cname symbol Column name.
// @param tdirs fileSymbols Table directories, the most recent last.
// @return dict sf: the sym files of the database; fallback: the sym file addCol would choose for the table, or the
//      EDOMAIN error to signal if it is needed; syms: names of the loaded sym files mapped to their symbols.
fnColEnum:{[db:`s;cname:`s;tdirs]
    sf: symFiles db;
    fb: @[pickDomain[db;([domain:`; domaincheck:1b]);]; tabDomains[db;last tdirs]; {x}];
    hd: {[sf;cname;tdir] firstDomain[get tdir,cname] inter sf}[sf;cname] each tdirs;
    ld: distinct raze hd;
    / fb is a string if it is an error
    if[-11h ~ type fb; if[(fb in sf) and any 0=count each hd; ld: distinct ld, fb]];
    ([sf; fallback: fb; syms: ld!get each .Q.dd[db;] each ld])
 };

// @brief The domain of a column, from the type of a simple column or the first item at each level of a nested one.
// It is enough to choose the sym files to load: an item enumerated against another one makes fnColDomain fail anyway,
// and a partition whose sym file is not loaded, for example after an untyped empty first item, is processed again on
// the main thread. Only the header of a simple column is read.
// @param c any Column data.
// @return symbols The domain name, or empty if the column is not enumerated.
firstDomain:{[c]
    t: type c;
    if[abs[t] within 20 76; :enlist key c];
    if[(t in 0 77h) and 0<count c; :.z.s first c];
    `$()
 };

// @brief Sym file to enumerate the symbols of a fnCol result against: the one the column is enumerated against in
// this table directory, so that a partition keeps its sym file, or the fallback if the column is not enumerated.
// @param en dict From fnColEnum.
// @param oldVal any Column data in the table directory.
// @param loc string Table directory, for the error message.
// @return symbol|string The sym file, or the EDOMAIN error to signal.
fnColDomain:{[en;oldVal;loc]
    d: allDomains[oldVal] inter en`sf;
    if[1<count d; :"EDOMAIN: Column in ", loc, " is enumerated against several sym files: ", ", " sv string d];
    $[count d; first d; en`fallback]
 };

// @brief Enumerate a list of symbols, or a list of symbol vectors, against a sym file.
// A peach thread cannot extend a sym file: it looks the symbols up in the loaded content of the sym file.
// @param db fileSymbol Path to database root.
// @param d symbol|string Sym file from fnColDomain, or the error to signal.
// @param syms dict Names of the loaded sym files mapped to their symbols.
// @param main boolean 1b on the main thread, which enumerates against the sym file and extends it.
// @param v symbols|list Result of the fnCol function.
// @return enum|list The enumerated result, or (::) if the sym file is not loaded or lacks some of v.
enumResult:{[db:`s;d;syms;main;v]
    if[10h ~ type d; 'd];
    if[main; :.Q.ens[db;([] c: v);d]`c];
    if[not d in key syms; :(::)];
    s: syms d;
    i: $[11h=type v; s?v; s?/:v];
    if[any count[s]=raze i; :(::)];
    $[11h=type v; d!i; d!/:i]
 };


// @brief Verify reorder colums parameters are valid,
// i.e. not the same as current order and all columns exist in the table.
// @param new New ordering of the columns.
// @param current Current column names of the table.
verifyReorderCols:{[new:`S; current:`S]
    if[count[new] <> count distinct new; fail[`EDUP] "Duplicate column(s): ", "," sv string where 1<count each group new];
    if[current ~ new; fail[`ESAME] "New column order is the same as current order"];
    if[not all exists:new in current;
        fail[`ENOTFOUND] "Unknown column(s): ","," sv string new where not exists];
 };

// @brief Null value of a column: a typed null for a simple column, an empty item for a nested column.
// @param c any Column data.
nullOf:{[c] $[0>type first c; first 0#c; 0#first c]};

// @brief Signal an error if a table directory has no .d, before anything is written.
// @param tdirs fileSymbols Table directories.
checkDotDExist:{[tdirs] checkTablePathsExist .Q.dd[;`.d] each tdirs; tdirs};

// @brief Signal an error if missing columns cannot be added to a table directory safely:
// .d must exist, the reference must have the files of the missing columns, and no file of a missing column may exist, because it would be overwritten with nulls.
// @param goodTdir fileSymbol Path of a table directory which has no missing columns.
// @param tdir fileSymbol Table directory.
check1MissingCols:{[goodTdir:`s;tdir:`s]
    ds: .Q.dd[;`.d] each (goodTdir;tdir);
    nod: ds where {()~key x} each ds;
    if[count nod; fail[`ENOTFOUND] "kdb+ object not found at: ", 1_string first nod];
    missing: (get goodTdir,`.d) except get tdir,`.d;
    lost: missing where not missing in key goodTdir;
    if[count lost; fail[`ENOTFOUND] "Column file(s) listed in .d are missing from the reference: ", ("," sv string lost), " in ", 1_string goodTdir];
    first1: first get tdir,`.d;
    if[count[missing] and not first1 in key tdir; fail[`ENOTFOUND] "Column file ", string[first1], " listed in .d is missing from ", 1_string tdir];
    found: raze colFiles[tdir;] each missing;
    if[count found; fail[`EEXIST] "Column file(s) not listed in .d, would be overwritten: ", ("," sv string found), " in ", 1_string tdir];
 };

// @brief Add missing columns to a single database table.
// All missing column files are written before .d is replaced.
// @return boolean 1b if any column was added.
// @param goodTdir fileSymbol Path of a table directory which has no missing columns.
// @param tdir fileSymbol Table directory.
add1MissingCols:{[goodTdir:`s;tdir:`s]
    logInfo "Processing ", 1_string tdir;
    goodCols: getColNames goodTdir;
    colNames: getColNames tdir;
    if[count missing: goodCols except colNames;
        len: count get tdir,first colNames;
        {[tdir;goodTdir;len;c]
            writeCol[tdir;c;len;nullOf get goodTdir,c;getCompParam[.Q.dd[goodTdir;c]]]
        }[tdir;goodTdir;len] each missing;
        setDotD[tdir; goodCols,colNames except goodCols];
        logInfo "Added column(s) ", (", " sv string missing), " to ", 1_string tdir
    ];
    0<count missing
 };
