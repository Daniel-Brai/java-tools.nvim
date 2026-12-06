package com.example.shop;

import java.util.ArrayList;
import java.util.LinkedList;
import java.util.List;

class QueueOps {

    static String first(List<String> names) {
        return names.get(0);
    }

    static String last(ArrayList<String> names) {
        return names.get(names.size() - 1);
    }

    static String dropLast(List<String> names) {
        return names.remove(names.size() - 1);
    }

    static String dropFirst(LinkedList<String> names) {
        return names.remove(0);
    }
}
