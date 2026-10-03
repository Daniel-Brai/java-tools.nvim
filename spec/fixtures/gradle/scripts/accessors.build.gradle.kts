plugins {
    alias(libs.plugins.flyway)
}
dependencies {
    implementation(libs.guava)
    implementation(tools.okhttp)
    implementation(shared.thing)
    implementation(libs.junit)
    implementation(libs.nope)
}
