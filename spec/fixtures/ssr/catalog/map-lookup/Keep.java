package com.acme.stats;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

public class CountersKeep {

    private final Map<String, Integer> counts = new HashMap<>();
    private final Map<String, List<String>> groups = new HashMap<>();

    int sideEffectInDefault(String key) {
        return counts.containsKey(key) ? counts.get(key) : expensiveDefault();
    }

    int differentKey(String key, String other) {
        return counts.containsKey(key) ? counts.get(other) : 0;
    }

    int keyWithACall(User user) {
        return counts.containsKey(user.name()) ? counts.get(user.name()) : 0;
    }

    int mapFromACall(Registry registry, String key) {
        return registry.counts().containsKey(key) ? registry.counts().get(key) : 0;
    }

    int partOfCondition(String key, boolean strict) {
        return strict && counts.containsKey(key) ? counts.get(key) : 0;
    }

    void usedAsValue(String key) {
        Integer old = counts.put(key, counts.getOrDefault(key, 0) + 1);
        audit(old);
    }

    void addsTwo(String key) {
        counts.put(key, counts.getOrDefault(key, 0) + 2);
    }

    void otherKey(String key, String other) {
        counts.put(key, counts.getOrDefault(other, 0) + 1);
    }

    void constructorWithArguments(String key, String value) {
        if (!groups.containsKey(key)) {
            groups.put(key, new ArrayList<>(16));
        }
        groups.get(key).add(value);
    }

    void otherMapAfterwards(String key, String value) {
        if (!groups.containsKey(key)) {
            groups.put(key, new ArrayList<>());
        }
        archive.get(key).add(value);
    }

    void elseBranch(String key, String value, boolean fresh) {
        if (fresh) {
            reset();
        } else if (!groups.containsKey(key)) {
            groups.put(key, new ArrayList<>());
        }
        groups.get(key).add(value);
    }

    void lambdaNameTaken(String k, String value) {
        if (!groups.containsKey(k)) {
            groups.put(k, new ArrayList<>());
        }
        groups.get(k).add(value);
    }
}
