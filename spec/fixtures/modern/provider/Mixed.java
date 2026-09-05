package com.example.shop;

import java.util.List;
import java.util.stream.Collectors;

class CustomerReport {

    static final String SQL = "select *\n"
        + "from customers\n"
        + "where points = 1\n";

    static class Customer {
        int points = 3;
    }

    static int use(Object value) {
        if (value instanceof Customer) {
            Customer customer = (Customer) value;
            return customer.points;
        }
        return 0;
    }

    static String name(int day) {
        String label;
        switch (day) {
            case 1:
                label = "one";
                break;
            default:
                label = "many";
        }
        return label;
    }

    static boolean blank(String text) {
        return text.trim().isEmpty();
    }

    static int count(List<String> names) {
        return names.stream().collect(Collectors.toList()).size();
    }

    static String run() {
        Customer customer = new Customer();
        return String.valueOf(customer.points);
    }
}
