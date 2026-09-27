package com.shop;

import org.springframework.stereotype.Component;

@Component
public class FlatPricing implements Pricing {
    public long price(Long id) {
        return 1L;
    }
}
