package com.shop;

import org.testcontainers.containers.PostgreSQLContainer;
import org.testcontainers.junit.jupiter.Testcontainers;

@Testcontainers
class OrderIT {
    static PostgreSQLContainer<?> db = new PostgreSQLContainer<>("postgres:17");
}
