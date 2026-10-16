package com.example.jobs;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

class JobRunner {

    void run() throws Exception {
        ExecutorService executor = Executors.newFixedThreadPool(4);
        Future<Integer> result = executor.submit(() -> 1);
        System.out.println(result.get());
    }
}
