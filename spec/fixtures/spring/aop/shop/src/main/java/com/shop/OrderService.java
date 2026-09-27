package com.shop;

import org.springframework.stereotype.Service;

@Service
public class OrderService {
    public String place(String order, int qty) {
        return order;
    }

    public void cancel(Long id) {
    }

    @Audited
    public void ship() {
    }

    private void audit() {
    }
}
