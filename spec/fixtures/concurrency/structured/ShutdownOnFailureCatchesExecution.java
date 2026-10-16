package com.example.orders;

import java.util.concurrent.ExecutionException;
import java.util.concurrent.StructuredTaskScope;

class OrderLoader {

    void load() throws Exception {
        try (var scope = new StructuredTaskScope.ShutdownOnFailure()) {
            var order = scope.fork(() -> 1);
            scope.join().throwIfFailed();
        } catch (ExecutionException e) {
        }
    }
}
