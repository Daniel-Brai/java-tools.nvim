package com.example.shop;

import java.util.List;

class Limits {

    static int limit = 100;

    static int swapped(int value) {
        return Math.max(10, Math.min(5, value));
    }

    static int longValue(long elapsed) {
        return (int) Math.max(0, Math.min(100, elapsed));
    }

    static double intValue(int count) {
        return Math.max(0.0, Math.min(1.0, count));
    }

    static int variableLow(int floor, int value) {
        return Math.max(floor, Math.min(100, value));
    }

    static int variableHigh(int value) {
        return Math.max(0, Math.min(limit, value));
    }

    static int sizeOf(List<String> names) {
        return Math.max(0, Math.min(100, names.size()));
    }

    static int computed(int value) {
        return Math.max(0, Math.min(100, Math.abs(value)));
    }

    static int field(Box box) {
        return Math.max(0, Math.min(100, box.value));
    }

    static int sameKind(int a, int b) {
        return Math.max(a, Math.min(b, 100));
    }

    static class Box {

        int value;
    }
}
