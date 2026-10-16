package com.example.shop;

import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Executor;

class PriceCalculator {

    private final Executor executor;

    PriceCalculator(Executor executor) {
        this.executor = executor;
    }

    CompletableFuture<Integer> calculate() {
        return CompletableFuture.supplyAsync(() -> 1);
    }
}
