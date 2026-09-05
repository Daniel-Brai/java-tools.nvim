package com.example.shop;

import java.util.List;

class CustomerLookup {

    static class Customer {
        int points = 3;
    }

    static int pointsOf(Object value) {
        if (!(value instanceof Customer)) {
            return -1;
        }
        Customer customer = (Customer) value;
        return customer.points;
    }

    static void printAll(List<Object> values) {
        for (Object item : values) {
            if (!(item instanceof Customer)) {
                continue;
            }
            Customer customer = (Customer) item;
            System.out.println(customer.points);
        }
    }
}
