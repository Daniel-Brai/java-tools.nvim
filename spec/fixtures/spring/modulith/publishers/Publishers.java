package com.shop;

public class Publishers {
    void place() {
        events.publishEvent(new OrderPlaced(1));
    }

    void pay(OrderPaid paid) {
        events.publishEvent(paid);
    }

    void ship() {
        var shipped = new OrderShipped();
        registerEvent(shipped);
    }
}
