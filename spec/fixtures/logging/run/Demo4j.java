package com.shop;

import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;
import org.apache.logging.log4j.ThreadContext;
import org.apache.logging.log4j.core.LoggerContext;

public class Demo4j {

    public static void main(String[] args) {
        Logger log = LogManager.getLogger(Demo4j.class);

        ThreadContext.put("requestId", "req-42");
        log.info("hello from {}", Thread.currentThread().getName());
        ThreadContext.remove("requestId");

        LoggerContext context = (LoggerContext) LogManager.getContext(false);

        System.out.println("context " + context.getClass().getSimpleName());
        System.out.println("root " + context.getConfiguration().getRootLogger().getClass().getName());

        LogManager.shutdown();
    }
}
