package com.example.shop;

class CustomerLookup {

    static class Customer {
        int points = 3;
    }

    Object fallback;

    int pointsOf(Object value) {
        if (value instanceof Customer) {
            Customer customer = (Customer) this.fallback;
            return customer.points;
        }
        return 0;
    }
}
