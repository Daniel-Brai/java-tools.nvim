package com.shop.orders;

import org.springframework.beans.factory.annotation.Autowired;

import java.time.Clock;

public class OrderService {

    private final Clock clock;

    public OrderService(Clock clock) {
        this.clock = clock;
    }
}
