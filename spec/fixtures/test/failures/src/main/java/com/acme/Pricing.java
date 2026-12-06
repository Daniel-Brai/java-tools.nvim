package com.acme;

import java.util.List;

public class Pricing {

    public int total(List<Integer> prices) {
        if (prices.isEmpty()) {
            throw new IllegalStateException("empty cart");
        }

        return prices.stream().mapToInt(Integer::intValue).sum();
    }
}
