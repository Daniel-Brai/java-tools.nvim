package com.shop.inventory;

import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;

@FeignClient(name = "orders", path = "/orders")
public interface OrdersClient {
    @GetMapping("/{orderId}")
    Order find(@PathVariable Long orderId);

    @DeleteMapping("/{orderId}/lines")
    void clear(@PathVariable Long orderId);
}
