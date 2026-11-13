package com.acme.shop.shopapp;

import com.acme.shop.shopcore.ShopCore;

public class Main {

    public static void main(String[] args) {
        String who = args.length > 0 ? args[0] : "world";

        System.out.println(greeting(who));
    }

    static String greeting(String who) {
        return String.join(" | ", "Hello from shop-app", new ShopCore().greet(who));
    }
}
