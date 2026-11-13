plugins {
    application
    id("java-conventions")
}

dependencies {
    implementation(project(":core"))
    implementation(project(":util"))
}

application {
    mainClass.set("com.acme.shop.cli.Main")
}
