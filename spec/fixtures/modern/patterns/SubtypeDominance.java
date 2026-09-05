package com.example.text;

class TextMeasurer {

    static int length(Object value) {
        if (value instanceof CharSequence sequence) {
            return sequence.length();
        } else if (value instanceof String text) {
            return text.length();
        }
        return 0;
    }
}
