package com.example.notifications;

import org.springframework.scheduling.annotation.Async;

import java.util.concurrent.CompletableFuture;

class NotificationService {

    @Async
    public String load() {
        return "";
    }

    @Async
    public CompletableFuture<String> loadLater() {
        return null;
    }

    @Async
    public void send() {
    }
}
