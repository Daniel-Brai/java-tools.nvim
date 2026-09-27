package com.shop;

import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.annotation.web.configurers.AbstractHttpConfigurer;

public class SecurityConfig {
    void configure(HttpSecurity http) throws Exception {
        http.csrf(csrf -> csrf.disable()).formLogin(AbstractHttpConfigurer::disable);
    }
}
