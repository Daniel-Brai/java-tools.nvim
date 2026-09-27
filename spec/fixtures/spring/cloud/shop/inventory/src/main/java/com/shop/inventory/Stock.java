package com.shop.inventory;

import io.github.resilience4j.circuitbreaker.annotation.CircuitBreaker;
import io.github.resilience4j.retry.annotation.Retry;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Service;

@Service
public class Stock {
    @KafkaListener(topics = "order-created", groupId = "inventory")
    void reserve(String id) {
    }

    @KafkaListener(topics = "order-cancelled")
    void release(String id) {
    }

    @CircuitBreaker(name = "orders")
    void check() {
    }

    @Retry(name = "flaky")
    void retry() {
    }
}
