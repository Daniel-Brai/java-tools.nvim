package com.example.shop;

class TextChecks {

    static boolean isBlankTrimmed(String text) {
        return text.trim().isEmpty();
    }

    static boolean isNotBlankStripped(String text) {
        return !text.strip().isEmpty();
    }

    static boolean isBlankByLength(String text) {
        return text.trim().length() == 0;
    }
}
