rootProject.name = "demo"
dependencyResolutionManagement {
    repositories { mavenCentral() }
    versionCatalogs {
        create("tools") { from(files("gradle/tools.versions.toml")) }
        create("shared") {
            from("com.acme:catalog:1.0.0")
        }
    }
}

include(":core")
