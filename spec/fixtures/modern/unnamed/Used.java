package com.example.shop;

import java.util.List;
import java.util.Map;
import java.util.function.Function;
import java.util.function.Supplier;

class Reading {

    record Point(int x, int y) {}

    enum Color {
        RED,
        GREEN,
        BLUE
    }

    static int parse(String text) {
        try {
            return Integer.parseInt(text);
        } catch (NumberFormatException e) {
            throw new IllegalStateException(e);
        }
    }

    static Supplier<String> later(String text) {
        try {
            return () -> text;
        } catch (IllegalStateException e) {
            return () -> e.getMessage();
        }
    }

    static Function<String, Function<String, String>> nested() {
        return first -> second -> first + second;
    }

    static int unusedParameter(String text) {
        return 1;
    }

    static int arrows(Object value, Color color) {
        int shade =
                switch (color) {
                    case RED, GREEN -> 1;
                    case BLUE -> 2;
                };

        return switch (value) {
            case Point(int x, int y) -> shade;
            default -> 0;
        };
    }

    static void print(Map<String, String> names, List<String> keys) {
        names.forEach((key, value) -> System.out.println(key + value));
        keys.forEach(key -> System.out.println(key));
    }

    static void already() {
        try {
            Integer.parseInt("1");
        } catch (NumberFormatException _) {
            System.out.println("no number");
        }
    }
}
