package com.shop;

import org.springframework.stereotype.Service;

@Service
public class Greeter {
    private int count;

    public String hello() {
        return "hi";
    }

    @org.springframework.context.annotation.Bean
    public Object other() {
        return null;
    }
}
