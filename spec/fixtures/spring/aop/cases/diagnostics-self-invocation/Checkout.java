package com.shop;

import org.springframework.stereotype.Service;

@Service
public class Checkout {
    private Checkout other;

    public void pay() {
    }

    public void run() {
        this.pay();
        other.pay();
        pay();
    }
}
