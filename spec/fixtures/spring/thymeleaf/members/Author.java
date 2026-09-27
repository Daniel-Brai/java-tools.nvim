package com.shop;

import lombok.Getter;

@Getter
public class Author extends Person {
    private int born;

    public boolean isAlive() {
        return true;
    }
}
