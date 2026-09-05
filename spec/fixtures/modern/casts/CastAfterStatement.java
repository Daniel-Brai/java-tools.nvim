package com.example.shop;

class CustomerLookup {

    static class Customer {
        int points = 3;
    }

    static int pointsOf(Object value) {
        if (value instanceof Customer) {
            System.out.println();
            Customer customer = (Customer) value;
            return customer.points;
        }
        return 0;
    }
}
