package com.example.notifications;

import java.util.concurrent.CompletableFuture;

class TotalCalculator {

    void sum(CompletableFuture<Integer> first, CompletableFuture<Integer> second) {
        first.thenApply(value -> value + second.join());
    }
}
