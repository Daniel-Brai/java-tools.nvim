package com.shop;

import lombok.RequiredArgsConstructor;

@RequiredArgsConstructor
public class Reporter {

    private final String name;

    public void report(int count) {
        System.out.println("Report " + name + ": " + count);
    }
}
