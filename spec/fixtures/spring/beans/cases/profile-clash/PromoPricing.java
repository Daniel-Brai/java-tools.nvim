package com.shop;

import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Service;

@Profile("promo")
@Service
public class PromoPricing implements Pricing {
}
