package com.shop;

import java.util.List;

public class Order {
    private String label;

    private int count;

    private List<Address> places;

    public String getLabel() {
        return label;
    }

    public int getCount() {
        return count;
    }

    public List<Address> getPlaces() {
        return places;
    }
}
