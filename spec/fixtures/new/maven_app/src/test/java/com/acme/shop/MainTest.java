package com.acme.shop;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class MainTest {

    @Test
    void greetsByName() {
        assertEquals("Hello from greeter, world", Main.greeting("world"));
    }
}
