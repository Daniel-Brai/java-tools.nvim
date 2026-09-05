package com.example.shop;

import java.util.Optional;

class NicknameChecks {

    static boolean none(Optional<String> nickname) {
        return !nickname.isPresent();
    }
}
