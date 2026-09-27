package com.shop;

import org.springframework.security.web.servlet.util.matcher.MvcRequestMatcher;

public class SecurityConfig {
    void configure() {
        new MvcRequestMatcher(null, "/a");
    }
}
