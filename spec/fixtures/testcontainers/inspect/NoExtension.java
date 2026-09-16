package com.shop;

import org.testcontainers.containers.PostgreSQLContainer;
import org.testcontainers.junit.jupiter.Container;

class OrderIT {
    @Container
    static PostgreSQLContainer<?> db = new PostgreSQLContainer<>("postgres:17");
}
