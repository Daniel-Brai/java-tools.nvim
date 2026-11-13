# shop

A Java 25 project with 1 library and 1 application, built with Maven.

## Modules

- `shop-core`, a library
- `shop-app`, an application that uses `shop-core`

## Build and test

    ./mvnw verify

This compiles the code and runs the tests of every module.

## Run

    ./mvnw -q -pl shop-app -am compile exec:java

It prints `Hello from shop-app | Hello, world (from shop-core)`.

Pass a name to greet someone else, for example `-Dexec.args=Ada`.
