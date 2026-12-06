package com.acme.shop;

import com.acme.billing.PaymentClient;
import com.acme.stock.Warehouse;
import java.util.List;
import org.springframework.stereotype.Service;

@Service
public class OrderService {

    private final OrderRepository orders;
    private final PaymentClient paymentClient;
    private final List<Warehouse> warehouses;

    public OrderService(OrderRepository orders, PaymentClient paymentClient, List<Warehouse> warehouses) {
        this.orders = orders;
        this.paymentClient = paymentClient;
        this.warehouses = warehouses;
    }
}
