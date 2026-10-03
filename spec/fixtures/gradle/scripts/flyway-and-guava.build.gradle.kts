plugins {
    id("org.springframework.boot") version "3.2.0"
    id("org.flywaydb.flyway") version "$flywayVersion"
}
val flywayVersion = "10.0.0"
val guavaVersion = "30.0-jre"
dependencies {
    implementation("org.jsoup:jsoup:1.17.1")
    implementation("com.google.guava:guava:$guavaVersion")
    implementation(libs.junit)
}
