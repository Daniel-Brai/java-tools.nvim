package com.shop;

import org.testcontainers.containers.PostgreSQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

@Testcontainers
class OrderIT {
    @Container
    static PostgreSQLContainer<?> db = new PostgreSQLContainer<>("postgres:17");
}
