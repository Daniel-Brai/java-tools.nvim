package com.example.shop;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.BiFunction;

class Parsing {

    static int parse(String text) {
        try {
            return Integer.parseInt(text);
        } catch (NumberFormatException e) {
            return 0;
        }
    }

    static int either(String text) {
        try {
            return Integer.parseInt(text);
        } catch (IllegalStateException | IllegalArgumentException e) {
            return -1;
        }
    }

    static Map<String, Integer> lengths(List<String> names) {
        Map<String, Integer> out = new HashMap<>();
        names.forEach(name -> out.merge("all", 1, Integer::sum));
        out.forEach((key, value) -> System.out.println(value));
        BiFunction<String, Integer, String> typed = (String key, Integer count) -> key;
        return out;
    }
}
