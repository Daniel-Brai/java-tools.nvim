package com.shop;

import org.springframework.stereotype.Service;

@Service
public class Checkout {
    private final Pricing pricing;

    public Checkout(Pricing pricing) {
        this.pricing = pricing;
    }
}
