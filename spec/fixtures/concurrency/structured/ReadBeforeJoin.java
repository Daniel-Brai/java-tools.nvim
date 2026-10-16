package com.example.orders;

import java.util.concurrent.StructuredTaskScope;

class OrderLoader {

    void load() throws Exception {
        try (var scope = StructuredTaskScope.open()) {
            var customer = scope.fork(() -> "customer");
            String early = customer.get();
            scope.join();
        }
    }
}
