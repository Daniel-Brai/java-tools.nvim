package com.example.shop;

class CustomerLookup {

    static class Customer {
        int points = 3;
    }

    static int pointsOf(Object value, boolean strict) {
        if (!(value instanceof Customer)) {
            if (strict) {
                return -1;
            }
        }
        Customer customer = (Customer) value;
        return customer.points;
    }
}
