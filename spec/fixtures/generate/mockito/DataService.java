package com.acme.shop;

import lombok.Data;
import lombok.NonNull;

@Data
public class DataService {

    private static final int LIMIT = 3;

    private final OrderRepository orders;
    private final Clock clock = Clock.systemUTC();
    @NonNull
    private String prefix;
    private int counter;
}
