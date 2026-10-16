package com.example.pricing;

import java.util.concurrent.StructuredTaskScope;

class QuoteFinder {

    String findQuote() throws Exception {
        try (var scope = new StructuredTaskScope.ShutdownOnSuccess<String>()) {
            scope.fork(() -> "quote");
            return scope.join().result();
        }
    }
}
