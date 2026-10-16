package com.example.jobs;

class CacheWarmer {

    static {
        Thread.ofVirtual().start(() -> {});
        try {
            Thread.sleep(5);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }
}
