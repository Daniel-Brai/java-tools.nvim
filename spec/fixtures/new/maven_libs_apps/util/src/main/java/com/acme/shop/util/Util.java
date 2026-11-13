package com.acme.shop.util;

import com.acme.shop.core.Core;

public final class Util {

    private final Core core = new Core();

    public String greet(String name) {
        return "util -> " + core.greet(name);
    }
}
