package com.acme.shop;

import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

@Service
@RequiredArgsConstructor
public class LombokWithConstructor {

    private final OrderRepository orders;
    private final PaymentClient payments;

    public LombokWithConstructor(OrderRepository orders) {
        this.orders = orders;
        this.payments = null;
    }
}
