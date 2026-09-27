package com.shop;

import jakarta.annotation.security.RolesAllowed;
import org.springframework.security.access.annotation.Secured;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.core.userdetails.User;

public class AccessRules {
    @PreAuthorize("hasRole('ADMIN') or hasAuthority('book:write')")
    void edit() {
    }

    @Secured("ROLE_EDITOR")
    void review() {
    }

    @RolesAllowed("AUDITOR")
    void audit() {
    }

    void configure(HttpSecurity http) throws Exception {
        http.authorizeHttpRequests(auth -> auth.requestMatchers("/admin/**").hasRole("OWNER"));
        User.withUsername("jane").roles("USER");
    }
}
