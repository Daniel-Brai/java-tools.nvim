package com.acme.shop.core;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class CoreTest {

    @Test
    void greetsByName() {
        assertEquals("Hello, world (from core)", new Core().greet("world"));
    }
}
