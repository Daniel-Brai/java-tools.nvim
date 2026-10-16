package com.example.reports;

import java.util.concurrent.StructuredTaskScope;

class ReportJob {

    void run() throws Exception {
        try (var scope = StructuredTaskScope.open()) {
            scope.join();
        }
    }
}
