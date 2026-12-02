package com.shop;

import java.util.List;

public class Plain {

    private final List<String> names;

    public Plain(List<String> names) {
        this.names = names;
    }

    public int count() {
        return names.size();
    }
}
