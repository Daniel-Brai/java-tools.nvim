# shop

A Java 25 project with 2 libraries and 2 applications, built with Gradle.

## Modules

- `core`, a library
- `util`, a library that uses `core`
- `cli`, an application that uses `core` and `util`
- `web`, an application that uses `core`

## Build and test

    ./gradlew build

This compiles the code and runs the tests of every module.

## Run

The `cli` application:

    ./gradlew :cli:run

It prints `Hello from cli | Hello, world (from core) | util -> Hello, world (from core)`.

The `web` application:

    ./gradlew :web:run

It prints `Hello from web | Hello, world (from core)`.

Pass a name to greet someone else, for example `--args=Ada`.
