package com.example.shop;

import java.util.List;
import java.util.stream.Collectors;

class NameService {

    static List<String> add(List<String> names) {
        List<String> collected = names.stream().collect(Collectors.toList());
        collected.add("Alice");
        return collected;
    }

    static List<String> pass(List<String> names) {
        List<String> collected = names.stream().collect(Collectors.toList());
        return other(collected);
    }

    static List<String> returned(List<String> names) {
        return names.stream().collect(Collectors.toList());
    }

    static List<String> other(List<String> names) {
        return names;
    }
}
