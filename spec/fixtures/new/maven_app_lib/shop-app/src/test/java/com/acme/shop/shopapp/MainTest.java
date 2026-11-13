package com.acme.shop.shopapp;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class MainTest {

    @Test
    void greetsTheLibraries() {
        assertEquals("Hello from shop-app | Hello, world (from shop-core)", Main.greeting("world"));
    }
}
