package com.shop;

import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Service;

@Service
@Profile("dev")
public class Checkout {
    private final Pricing pricing;

    public Checkout(Pricing pricing) {
        this.pricing = pricing;
    }
}
