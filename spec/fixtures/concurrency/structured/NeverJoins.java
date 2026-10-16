package com.example.orders;

import java.util.concurrent.StructuredTaskScope;

class OrderLoader {

    void load() throws Exception {
        try (var scope = StructuredTaskScope.open()) {
            scope.fork(() -> "customer");
        }
    }
}
