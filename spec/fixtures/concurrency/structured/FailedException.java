package com.example.billing;

import java.util.concurrent.StructuredTaskScope;

class InvoiceExporter {

    void export() throws InterruptedException {
        try (var scope = StructuredTaskScope.open()) {
            scope.join();
        } catch (StructuredTaskScope.FailedException e) {
        }
    }
}
