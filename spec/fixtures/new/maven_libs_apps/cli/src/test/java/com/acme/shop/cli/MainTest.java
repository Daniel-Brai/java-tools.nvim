package com.acme.shop.cli;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class MainTest {

    @Test
    void greetsTheLibraries() {
        assertEquals("Hello from cli | Hello, world (from core) | util -> Hello, world (from core)", Main.greeting("world"));
    }
}
