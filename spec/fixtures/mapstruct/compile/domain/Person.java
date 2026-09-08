package com.shop;

import java.util.List;

public class Person {
    private Long id;

    private String name;

    private Address address;

    private List<String> tags;

    public Long getId() {
        return id;
    }

    public String getName() {
        return name;
    }

    public Address getAddress() {
        return address;
    }

    public List<String> getTags() {
        return tags;
    }
}
