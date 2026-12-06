package com.example.shop;

import com.example.i18n.Locale;

class Languages {

    static Locale english() {
        return new Locale("en");
    }

    static Locale none() {
        return new Locale();
    }
}
