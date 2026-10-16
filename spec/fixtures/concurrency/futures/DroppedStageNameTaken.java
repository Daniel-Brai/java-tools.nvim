package com.example.notifications;

import java.util.concurrent.CompletableFuture;

class NotificationSender {

    void notifyCustomer(CompletableFuture<Integer> pending) {
        int ex = 1;
        pending.thenAccept(value -> System.out.println(value));
    }
}
