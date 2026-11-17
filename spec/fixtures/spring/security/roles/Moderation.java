package com.shop;

import org.springframework.security.access.prepost.PreAuthorize;

public class Moderation {
    @PreAuthorize("hasRole('MODERATOR')")
    void hide() {
    }
}
