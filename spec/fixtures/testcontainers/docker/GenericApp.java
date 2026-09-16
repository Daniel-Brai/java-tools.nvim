package com.shop;

import org.testcontainers.containers.GenericContainer;

class GenericApp {
    GenericContainer<?> app = new GenericContainer<>("acme/app:1")
            .withExposedPorts(8080)
            .withEnv("MODE", "dev");
}
