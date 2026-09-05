package com.example.shop;

class CustomerService {

    static class Customer {
    }

    void run(Object source) {
        Customer customer = new Customer();
        Customer cast = (Customer) source;
        String name = "Alice";
        int count = 1;
        boolean active = true;
        long total = 1L;
        for (int i = 0; i < count; i++) {
            System.out.println(i);
        }
    }
}
