package com.example.shop;

class Inventory {

    static class Basket {

        Basket trim() {
            return this;
        }

        boolean isEmpty() {
            return true;
        }
    }

    static boolean isBasketEmpty(Basket basket) {
        return basket.trim().isEmpty();
    }

    static String label() {
        return "";
    }

    static boolean isLabelEmpty() {
        return label().trim().isEmpty();
    }
}
