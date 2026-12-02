package com.shop;

import java.io.IOException;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

public class Greeter {

    private static final Logger log = LoggerFactory.getLogger(Greeter.class);

    public void greet(String name, String other) {
        log.info("Hello {}", name);
        log.info("Hello {} and {}", name, other);
        log.info("Escaped \\{} for {}", name);
        log.info("Hello {} {}", name);
        log.info("Hello", name);
        log.warn("{} {} {}", name, other);
        log.debug("Nothing to fill");

        try {
            send();
        } catch (IOException e) {
            log.error("Could not greet {}", name, e);
            log.error("Could not greet {} {}", name, e);
        }
    }

    void send() throws IOException {
    }
}
