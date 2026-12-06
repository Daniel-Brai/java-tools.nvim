package com.example.shop;

import java.util.Collection;
import java.util.List;
import java.util.Map;
import java.util.Set;

class Lookups {

    static String viaMap(Map<Integer, String> names) {
        return names.get(0);
    }

    static boolean viaSet(Set<Integer> ids) {
        return ids.remove(0);
    }

    static boolean viaCollection(Collection<Integer> ids) {
        return ids.remove(0);
    }

    static String otherReceiver(List<String> names, List<String> others) {
        return names.get(others.size() - 1);
    }

    static String otherIndex(List<String> names) {
        return names.get(1) + names.get(names.size() - 2) + names.get(names.size());
    }

    static String viaField(Holder holder) {
        return holder.names.get(0);
    }

    static String viaCall(Holder holder) {
        return holder.names().get(0);
    }

    static String inferred() {
        var letters = List.of("a", "b");
        return letters.get(0);
    }

    static class Holder {

        List<String> names = List.of();

        List<String> names() {
            return names;
        }
    }
}
