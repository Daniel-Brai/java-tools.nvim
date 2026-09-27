package com.shop;

import org.springframework.security.web.util.matcher.AntPathRequestMatcher;

public class SecurityConfig {
    void configure() {
        new AntPathRequestMatcher("/a");
    }
}
