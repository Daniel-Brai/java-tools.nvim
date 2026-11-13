package com.acme.shop.util;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class UtilTest {

    @Test
    void greetsByName() {
        assertEquals("util -> Hello, world (from core)", new Util().greet("world"));
    }
}
