package com.example.shop;

class Flag {

    boolean isPresent() {
        return true;
    }
}

class NicknameChecks {

    static boolean none(Flag nickname) {
        return !nickname.isPresent();
    }
}
