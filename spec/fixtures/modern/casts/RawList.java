package com.example.shop;

import java.util.List;

class OrderPrinter {

    static int count(Object value) {
        if (value instanceof List) {
            List<String> names = (List<String>) value;
            return names.size();
        }
        return 0;
    }
}
