package com.acme.shop;

import lombok.Value;

@Value
public class ValueService {

    private static final int LIMIT = 3;

    OrderRepository orders;
    Clock clock = Clock.systemUTC();
    String prefix;
    int counter;
}
