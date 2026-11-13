# shop

A Java 25 project with 1 library and 1 application, built with Gradle.

## Modules

- `shop-core`, a library
- `shop-app`, an application that uses `shop-core`

## Build and test

    ./gradlew build

This compiles the code and runs the tests of every module.

## Run

    ./gradlew :shop-app:run

It prints `Hello from shop-app | Hello, world (from shop-core)`.

Pass a name to greet someone else, for example `--args=Ada`.
