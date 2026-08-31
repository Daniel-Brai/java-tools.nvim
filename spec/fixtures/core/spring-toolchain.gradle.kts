plugins {
    id("org.springframework.boot") version "3.5.0"
}

java {
    toolchain {
        languageVersion = JavaLanguageVersion.of(21)
    }
}

dependencies {
    implementation("org.springframework.boot:spring-boot-starter-thymeleaf")
}
