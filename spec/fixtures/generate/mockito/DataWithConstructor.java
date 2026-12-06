package com.acme.shop;

import lombok.Data;

@Data
public class DataWithConstructor {

    private final OrderRepository orders;
    private final PaymentClient payments;

    public DataWithConstructor(PaymentClient payments) {
        this.orders = null;
        this.payments = payments;
    }
}
