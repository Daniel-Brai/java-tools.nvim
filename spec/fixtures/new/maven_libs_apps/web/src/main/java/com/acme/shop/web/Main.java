package com.acme.shop.web;

import com.acme.shop.core.Core;

public class Main {

    public static void main(String[] args) {
        String who = args.length > 0 ? args[0] : "world";

        System.out.println(greeting(who));
    }

    static String greeting(String who) {
        return String.join(" | ", "Hello from web", new Core().greet(who));
    }
}
