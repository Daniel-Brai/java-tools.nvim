package com.shop;

import org.junit.jupiter.api.BeforeAll;
import org.testcontainers.containers.PostgreSQLContainer;
import org.testcontainers.junit.jupiter.Testcontainers;

@Testcontainers
class OrderIT {
    static PostgreSQLContainer<?> db = new PostgreSQLContainer<>("postgres:17");

    @BeforeAll
    static void up() {
        db.start();
    }
}
