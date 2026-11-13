package com.acme.shop.web;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class MainTest {

    @Test
    void greetsTheLibraries() {
        assertEquals("Hello from web | Hello, world (from core)", Main.greeting("world"));
    }
}
