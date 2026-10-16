package com.example.notifications;

import java.util.concurrent.CompletableFuture;

class TotalCalculator {

    void sum(CompletableFuture<Integer> first, CompletableFuture<Integer> second) {
        CompletableFuture.allOf(first, second).thenApply(done -> first.join() + second.join());
    }
}
