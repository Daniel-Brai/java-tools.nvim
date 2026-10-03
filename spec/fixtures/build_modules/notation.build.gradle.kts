dependencies {
    implementation(platform("org.springframework.boot:spring-boot-dependencies:3.3.0"))
    api(enforcedPlatform("org.junit:junit-bom:${property("junitVersion")}"))
    implementation(project(":core"))
    implementation project(':service')
    implementation group: 'org.jsoup', name: 'jsoup', version: '1.17.1'
    implementation "com.fasterxml.jackson.core:jackson-databind:$jacksonVersion"
}
