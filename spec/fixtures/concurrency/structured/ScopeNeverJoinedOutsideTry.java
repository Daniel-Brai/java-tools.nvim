package com.example.orders;

import java.util.concurrent.StructuredTaskScope;

class OrderLoader {

    void load() {
        var scope = StructuredTaskScope.open();
        scope.fork(() -> 1);
    }
}
