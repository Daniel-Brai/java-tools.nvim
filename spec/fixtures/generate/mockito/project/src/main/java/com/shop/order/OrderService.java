package com.shop.order;

import com.shop.billing.PaymentClient;
import java.util.Optional;

public class OrderService {

    private final OrderRepository orders;
    private final PaymentClient payments;
    private final Optional<OrderRepository> archive;

    public OrderService(OrderRepository orders, PaymentClient payments, Optional<OrderRepository> archive, String label) {
        this.orders = orders;
        this.payments = payments;
        this.archive = archive;
    }
}
