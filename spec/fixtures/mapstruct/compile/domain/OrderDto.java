package com.shop;

public class OrderDto {
    private Address label;

    private String count;

    private String places;

    public void setLabel(Address label) {
        this.label = label;
    }

    public void setCount(String count) {
        this.count = count;
    }

    public void setPlaces(String places) {
        this.places = places;
    }
}
