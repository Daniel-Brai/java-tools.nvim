buildscript {
    repositories {
        mavenCentral()
    }
    dependencies {
        classpath("org.liquibase:liquibase-core:4.31.1")
    }
}

plugins {
    id("org.liquibase.gradle") version "3.0.2"
}

dependencies {
    liquibaseRuntime("org.liquibase:liquibase-core:4.31.1")
    liquibaseRuntime("org.postgresql:postgresql:42.7.1")
}

liquibase {
    activities.register("main") {}
}
