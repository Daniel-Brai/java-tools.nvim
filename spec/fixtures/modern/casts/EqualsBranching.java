package com.example.shop;

class Quantity {
    final int amount;

    Quantity(int amount) {
        this.amount = amount;
    }

    public boolean same(Object object) {
        return object instanceof Quantity && amount == 1 || ((Quantity) object).amount == amount;
    }
}
