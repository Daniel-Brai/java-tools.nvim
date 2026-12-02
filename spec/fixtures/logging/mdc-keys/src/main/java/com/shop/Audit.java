package com.shop;

import org.slf4j.MDC;

public class Audit {

    void run(String user, String tenant) {
        MDC.put("userId", user);

        try (MDC.MDCCloseable ignored = MDC.putCloseable("tenant", tenant)) {
            String id = MDC.get("userId");
        } finally {
            MDC.remove("userId");
        }
    }
}
