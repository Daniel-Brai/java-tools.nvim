package com.shop;

import java.util.List;

public class ItemDto {
    private String label;

    private int count;

    private List<Integer> places;

    public void setLabel(String label) {
        this.label = label;
    }

    public void setCount(int count) {
        this.count = count;
    }

    public void setPlaces(List<Integer> places) {
        this.places = places;
    }
}
