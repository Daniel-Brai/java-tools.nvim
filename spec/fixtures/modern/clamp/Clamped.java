package com.example.shop;

class Limits {

    static final int MIN_PERCENT = 0;
    static final int MAX_PERCENT = 100;

    static int percent(int value) {
        return Math.max(0, Math.min(100, value));
    }

    static int percentMirror(int value) {
        return Math.min(MAX_PERCENT, Math.max(MIN_PERCENT, value));
    }

    static int percentValueFirst(int value) {
        return Math.max(0, Math.min(value, 100));
    }

    static long ticks(long elapsed) {
        return Math.max(0L, Math.min(500L, elapsed));
    }

    static double ratio(double share) {
        return Math.max(0.0, Math.min(1.0, share));
    }

    static int shifted(int offset, int base) {
        return Math.min(100, Math.max(-100, offset + base));
    }
}
