package com.acme;

import java.util.ArrayList;
import java.util.List;

public class Cart {

    private final Pricing pricing = new Pricing();
    private final List<Integer> prices = new ArrayList<>();

    public int checkout() {
        return pricing.total(prices);
    }
}
