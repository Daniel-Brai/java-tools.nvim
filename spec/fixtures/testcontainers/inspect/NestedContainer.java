package com.shop;

import org.junit.jupiter.api.Nested;
import org.testcontainers.containers.PostgreSQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

@Testcontainers
class OrderIT {
    @Nested
    class Inner {
        @Container
        PostgreSQLContainer<?> db = new PostgreSQLContainer<>("postgres:17");
    }
}
