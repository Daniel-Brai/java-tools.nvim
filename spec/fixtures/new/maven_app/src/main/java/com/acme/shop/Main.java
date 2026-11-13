package com.acme.shop;

public class Main {

    public static void main(String[] args) {
        String who = args.length > 0 ? args[0] : "world";

        System.out.println(greeting(who));
    }

    static String greeting(String who) {
        return "Hello from greeter, " + who;
    }
}
