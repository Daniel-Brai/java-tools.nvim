package com.example.notifications;

import java.util.concurrent.CompletableFuture;

class NotificationSender {

    void notifyCustomer() {
        CompletableFuture.supplyAsync(() -> 1).thenAccept(value -> System.out.println(value));
    }
}
