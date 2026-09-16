package com.shop;

import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.testcontainers.containers.GenericContainer;
import org.testcontainers.containers.PostgreSQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;
import org.testcontainers.utility.DockerImageName;

@Testcontainers
class OrderIT {
    @Container
    @ServiceConnection
    static PostgreSQLContainer<?> db = new PostgreSQLContainer<>(DockerImageName.parse("postgres:17"))
            .withDatabaseName("shop")
            .withExposedPorts(5432, 9187);

    @Container
    static GenericContainer<?> cache = new GenericContainer<>("redis:7.2").withEnv("A", "b");
}
