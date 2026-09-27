package com.shop;

import org.springframework.security.config.annotation.web.builders.HttpSecurity;

public class SecurityConfig {
    void configure(HttpSecurity http) throws Exception {
        http.authorizeRequests().antMatchers("/a").access("hasRole('A')");
    }
}
