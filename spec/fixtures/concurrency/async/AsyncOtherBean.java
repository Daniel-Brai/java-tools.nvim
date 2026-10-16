package com.example.notifications;

import org.springframework.scheduling.annotation.Async;

class NotificationService {

    @Async
    public void send() {
    }

    void run(NotificationService other) {
        other.send();
    }
}
