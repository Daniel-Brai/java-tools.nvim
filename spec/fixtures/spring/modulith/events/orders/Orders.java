package com.shop.orders;

import org.springframework.context.ApplicationEventPublisher;

public class Orders {
    private final ApplicationEventPublisher events;

    public Orders(ApplicationEventPublisher events) {
        this.events = events;
    }

    void place() {
        events.publishEvent(new OrderPlaced(1));
    }
}
