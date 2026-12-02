package com.shop.logging;

import java.util.concurrent.Callable;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import org.slf4j.MDC;

public class WrapperDemo {

    public static void main(String[] args) throws Exception {
        ExecutorService pool = Executors.newSingleThreadExecutor();

        MDC.put("requestId", "req-7");

        Callable<String> read = MdcWrapper.callable(() -> MDC.get("requestId"));

        MDC.clear();
        pool.submit(() -> MDC.put("requestId", "worker-own")).get();

        String inside = pool.submit(read).get();
        String after = pool.submit(() -> MDC.get("requestId")).get();

        MDC.put("requestId", "req-8");

        String future = MdcWrapper.supplyAsync(() -> MDC.get("requestId"), pool).get();

        System.out.println("inside=" + inside + " after=" + after + " future=" + future);

        CompletableFuture.completedFuture(null).get();
        pool.shutdown();
    }
}
