package com.example.orders;

import java.util.concurrent.StructuredTaskScope;

class OrderLoader {

    void load() throws Exception {
        var scope = StructuredTaskScope.open();
        try {
            scope.fork(() -> 1);
            scope.join();
        } finally {
            scope.close();
        }
    }
}
