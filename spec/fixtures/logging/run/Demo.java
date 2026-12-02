package com.shop;

import java.util.Iterator;

import ch.qos.logback.classic.Logger;
import ch.qos.logback.classic.LoggerContext;
import ch.qos.logback.core.Appender;

import org.slf4j.LoggerFactory;
import org.slf4j.MDC;

public class Demo {

    public static void main(String[] args) {
        org.slf4j.Logger log = LoggerFactory.getLogger(Demo.class);

        MDC.put("requestId", "req-42");
        log.info("hello from {}", Thread.currentThread().getName());
        log.warn("careful");
        MDC.remove("requestId");

        LoggerContext context = (LoggerContext) LoggerFactory.getILoggerFactory();
        Logger root = context.getLogger(Logger.ROOT_LOGGER_NAME);

        for (Iterator<Appender<ch.qos.logback.classic.spi.ILoggingEvent>> it = root.iteratorForAppenders(); it.hasNext();) {
            Appender<ch.qos.logback.classic.spi.ILoggingEvent> appender = it.next();

            System.out.println("appender " + appender.getName() + " " + appender.getClass().getSimpleName());
        }

        context.stop();
    }
}
