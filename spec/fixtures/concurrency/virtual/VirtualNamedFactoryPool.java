package com.example.jobs;

import java.util.concurrent.Executors;

class JobRunner {

    void run() throws Exception {
        var pool = Executors.newCachedThreadPool(Thread.ofVirtual().name("worker-", 0).factory());
        pool.shutdown();
    }
}
