package com.example.orders;

import java.util.concurrent.StructuredTaskScope;

class OrderLoader {

    void load() throws Exception {
        var scope = StructuredTaskScope.open();
        scope.fork(() -> "customer");
        scope.join();
    }
}
