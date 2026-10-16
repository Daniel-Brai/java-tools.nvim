package com.example.jobs;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

class JobRunner {

    void run() throws Exception {
        ExecutorService pool = Executors.newFixedThreadPool(8, Thread.ofVirtual().factory());
        pool.shutdown();
    }
}
