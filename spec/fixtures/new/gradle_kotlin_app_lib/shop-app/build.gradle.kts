plugins {
    application
    id("java-conventions")
}

dependencies {
    implementation(project(":shop-core"))
}

application {
    mainClass.set("com.acme.shop.shopapp.Main")
}
