package com.example.shop;

import java.util.Locale;

class Languages {

    static Locale english() {
        return new Locale("en");
    }

    static Locale american() {
        return new Locale("en", "US");
    }

    static Locale posix() {
        return new Locale("en", "US", "POSIX");
    }
}
