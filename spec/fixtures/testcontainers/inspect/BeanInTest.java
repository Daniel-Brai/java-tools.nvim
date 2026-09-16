package com.shop;

import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.context.annotation.Bean;
import org.testcontainers.containers.PostgreSQLContainer;
import org.testcontainers.junit.jupiter.Testcontainers;

@SpringBootTest
@Testcontainers
class BeanInTest {
    @Bean
    @ServiceConnection
    PostgreSQLContainer<?> db() {
        return new PostgreSQLContainer<>("postgres:17");
    }
}
