package com.example.notifications;

import java.util.concurrent.CompletableFuture;

class NotificationSender {

    void recover(CompletableFuture<Integer> pending) {
        pending.thenAccept(value -> {}).exceptionally(error -> null);
    }

    void keep(CompletableFuture<Integer> pending) {
        var stage = pending.thenAccept(value -> {});
    }

    void await(CompletableFuture<Integer> pending) {
        pending.thenAccept(value -> {}).join();
    }
}
