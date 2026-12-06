package com.acme.stats;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

public class CountersFix {

    private static final int FALLBACK = -1;

    private final Map<String, Integer> counts = new HashMap<>();
    private final Map<String, Long> bytes = new HashMap<>();
    private final Map<String, List<String>> groups = new HashMap<>();

    int literalDefault(String key) {
        return counts.containsKey(key) ? counts.get(key) : 0;
    }

    int constantDefault(String key) {
        int found = counts.containsKey(key) ? counts.get(key) : FALLBACK;
        return found;
    }

    void count(String word) {
        counts.put(word, counts.getOrDefault(word, 0) + 1);
    }

    void countBytes(String word) {
        bytes.put(word, bytes.getOrDefault(word, 0L) + 1L);
    }

    void countBytesInt(String word) {
        bytes.put(word, bytes.getOrDefault(word, 0L) + 1);
    }

    void group(String key, String value) {
        if (!groups.containsKey(key)) {
            groups.put(key, new ArrayList<>());
        }
        groups.get(key).add(value);
    }

    void groupWithoutBraces(String key, String value) {
        if (!groups.containsKey(key)) groups.put(key, new ArrayList<>());
        groups.get(key).add(value);
    }
}
