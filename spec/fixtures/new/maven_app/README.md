# greeter

A small application for Java 25, built with Maven.

## Build and test

    ./mvnw verify

This compiles the code and runs the tests.

## Run

    ./mvnw -q compile exec:java

It prints `Hello from greeter, world`.

Pass a name to greet someone else, for example `-Dexec.args=Ada`.
