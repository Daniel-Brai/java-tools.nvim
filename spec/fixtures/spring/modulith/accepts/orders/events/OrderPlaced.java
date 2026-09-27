package com.shop.orders.events;

import org.springframework.modulith.NamedInterface;

@NamedInterface
public record OrderPlaced(long id) {
}
