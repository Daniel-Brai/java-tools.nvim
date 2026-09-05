package com.example.shop;

class Quantity {
    final int amount;

    Quantity(int amount) {
        this.amount = amount;
    }

    @Override
    public boolean equals(Object object) {
        return object instanceof Quantity && ((Quantity) object).amount == amount;
    }

    @Override
    public int hashCode() {
        return amount;
    }
}
