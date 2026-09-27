package com.shop;

public class SecurityConfig {
    void lookup(RequestList list) {
        list.requestMatchers("/a").permitAll();
    }
}
