package com.shop;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

@Service
public class Checkout {
    public Checkout(
            Pricing pricing,
            @Qualifier("salePricing") Pricing sale,
            Pricing flatPricing,
            ObjectMapper json,
            @Value("${shop.currency}") String currency) {
    }
}
