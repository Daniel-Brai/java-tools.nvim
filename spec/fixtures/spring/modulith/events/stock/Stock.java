package com.shop.stock;

import com.shop.orders.OrderPlaced;
import org.springframework.modulith.ApplicationModuleListener;

public class Stock {
    @ApplicationModuleListener
    void on(OrderPlaced event) {
    }
}
