package com.example.shop;

import java.util.List;

class Identifiers {

    static int head(List<Integer> ids) {
        return ids.get(0);
    }

    static void dropHead(List<Integer> ids) {
        ids.remove(0);
    }
}
