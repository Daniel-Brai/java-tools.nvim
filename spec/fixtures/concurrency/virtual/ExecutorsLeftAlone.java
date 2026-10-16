package com.example.jobs;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

class JobRunner {

    void shutDown() {
        var executor = Executors.newFixedThreadPool(4);
        executor.shutdown();
    }

    void closeWithTry() {
        try (var executor = Executors.newVirtualThreadPerTaskExecutor()) {
            executor.submit(() -> 1);
        }
    }

    void store() {
        var executor = Executors.newFixedThreadPool(4);
        keep(executor);
    }

    private void keep(ExecutorService executor) {
    }
}
