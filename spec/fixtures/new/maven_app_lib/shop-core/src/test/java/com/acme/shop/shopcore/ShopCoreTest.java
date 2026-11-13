package com.acme.shop.shopcore;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class ShopCoreTest {

    @Test
    void greetsByName() {
        assertEquals("Hello, world (from shop-core)", new ShopCore().greet("world"));
    }
}
