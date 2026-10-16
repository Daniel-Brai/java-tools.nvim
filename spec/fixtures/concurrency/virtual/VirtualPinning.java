package com.example.jobs;

class JobRunner {

    final Object lock = new Object();

    void run() throws Exception {
        Thread.ofVirtual().start(() -> {});
        synchronized (lock) {
            Thread.sleep(10);
        }
    }
}
