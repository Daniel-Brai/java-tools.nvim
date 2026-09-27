package com.shop.orders;

import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/orders")
public class OrderController {
    private final KafkaTemplate<String, String> kafkaTemplate;

    @GetMapping("/{id}")
    public Order get(@PathVariable Long id) {
        return null;
    }

    @PostMapping
    public Order create(@RequestBody Order order) {
        kafkaTemplate.send("order-created", String.valueOf(order.id()));
        return order;
    }
}
