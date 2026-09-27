package com.shop;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Service;

@ConditionalOnProperty(name = "pricing", havingValue = "flat", matchIfMissing = true)
@Service
public class FlatPricing implements Pricing {
}
