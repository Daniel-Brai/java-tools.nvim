plugins {
    application
    id("java-conventions")
}

dependencies {
    implementation(project(":core"))
}

application {
    mainClass.set("com.acme.shop.web.Main")
}
