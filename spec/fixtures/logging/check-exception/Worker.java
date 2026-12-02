package com.shop;

import java.io.IOException;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

public class Worker {

    private static final Logger log = LoggerFactory.getLogger(Worker.class);

    public void run(int attempt) {
        try {
            work();
        } catch (IOException e) {
            log.error("Failed to read: " + e.getMessage());
            log.error("Failed to write: {}", e);
            log.error(e.getMessage());
            log.warn("Retry {} failed: {}", attempt, e.getMessage());
            log.error("Gave up: " + e);
            log.error("Kept", e);
        }
    }

    void work() throws IOException {
    }
}
