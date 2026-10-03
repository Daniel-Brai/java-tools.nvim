dependencyResolutionManagement {
 versionCatalogs {
  create("x") { from(files(rootDir.resolve("a.toml"))) }
 }
}
