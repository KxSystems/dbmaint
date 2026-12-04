# DBMaint kdb-x installation

## Install module with qmamba

qmamba is a package manager for kdb-x. It is currently available in a private preview capacity. You are welcome to try it and provide feedback.
Follow the install instructions for [qmamba](https://github.com/KxSystems/qmamba/blob/main/README.md#installation).

```q
qmamba:use`kx.qmamba
qmamba.create "myenv"
qmamba.activate "myenv"
qmamba.install ([SPECS: "q-kx-dbmaint"; CHANNEL: enlist"kx"])
.dbmaint:use`kx.dbmaint
```

## Dependencies

DBMaint uses the following modules:

* **OS**: DBMaint copies, hard-links and moves files with the [OS module](https://code.kx.com/kdb-x/modules/os/os.html) (`kx.os`). Recent KDB-X installers install it by default. If it is missing, update your KDB-X installation.
* **Logging**: DBMaint logs the progress of each change. Unless you set your own logger with [`setLogger`](reference.md#logging), it creates one with the [KX Logging module](https://code.kx.com/kdb-x/modules/logging/overview.html) (`kx.log`), which in turn uses the `printf` module. qmamba installs both. To install them manually:

```bash
LATEST=$(curl -sI https://github.com/KxSystems/logging/releases/latest | awk -F'tag/' '/ocation:/{print $2}' | tr -d '\r') && \
curl -L https://github.com/KxSystems/logging/archive/refs/tags/$LATEST.zip -o logging.zip && \
unzip -j logging.zip "logging-$LATEST/log.q" -d $HOME/.kx/mod/kx/ && \
rm logging.zip

LATEST=$(curl -sI https://github.com/KxSystems/printf/releases/latest | awk -F'tag/' '/ocation:/{print $2}' | tr -d '\r') && \
curl -L https://github.com/KxSystems/printf/archive/refs/tags/$LATEST.zip -o printf.zip && \
unzip -j printf.zip "printf-$LATEST/printf.q" -d $HOME/.kx/mod/kx/ && \
rm printf.zip
```

## Installation

[`dbmaint.q`](../dbmaint.q) is written as a module, under kdb-x's module framework. Though modules can be loaded from anywhere if added to your `$QPATH`, we recommend installing to the `$HOME/.kx/mod/kx` folder. This is to avoid name clashes with other user defined modules, as well as providing a location for other KX modules to cross reference each other (e.g. the logging module references `printf`)

```bash
export QPATH="$QPATH:$HOME/.kx/mod"
mkdir -p ~/.kx/mod/kx/
cp dbmaint.q ~/.kx/mod/kx/
```

Now from anywhere you can import the DBMaint module.

```q
q)dbmaint:use`kx.dbmaint;
q)dbmaint.addCol[`:partDB;`trade;`side;0b]
```

Add the export to your bashrc or equivalent to persist across sessions.

## Running the tests

The tests in [`test.q`](../test.q) use the [Unit Test module](https://code.kx.com/kdb-x/modules/unit-test/overview.html) (`kx.test`) and the [Datagen module](https://code.kx.com/kdb-x/modules/datagen/overview.html) (`kx.datagen`), in addition to the dependencies above. Pass a scratch directory for the test database. The directory is deleted at the end.

```bash
cd public
q test.q /tmp/dbmaintTestDB -s 4
```

The process exits with status 1 if any assertion fails. Add `-junit report.xml` to write a JUnit report, or `-debug` to stay in the q session after the tests.
