package com.shop;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Service;

@ConditionalOnProperty(name = "pricing", havingValue = "promo")
@Service
public class PromoPricing implements Pricing {
}
