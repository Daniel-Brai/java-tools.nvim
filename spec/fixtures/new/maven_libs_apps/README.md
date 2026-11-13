# shop

A Java 25 project with 2 libraries and 2 applications, built with Maven.

## Modules

- `core`, a library
- `util`, a library that uses `core`
- `cli`, an application that uses `core` and `util`
- `web`, an application that uses `core`

## Build and test

    ./mvnw verify

This compiles the code and runs the tests of every module.

## Run

The `cli` application:

    ./mvnw -q -pl cli -am compile exec:java

It prints `Hello from cli | Hello, world (from core) | util -> Hello, world (from core)`.

The `web` application:

    ./mvnw -q -pl web -am compile exec:java

It prints `Hello from web | Hello, world (from core)`.

Pass a name to greet someone else, for example `-Dexec.args=Ada`.
