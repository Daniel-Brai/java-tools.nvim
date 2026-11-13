package com.acme.shop.cli;

import com.acme.shop.core.Core;
import com.acme.shop.util.Util;

public class Main {

    public static void main(String[] args) {
        String who = args.length > 0 ? args[0] : "world";

        System.out.println(greeting(who));
    }

    static String greeting(String who) {
        return String.join(" | ", "Hello from cli", new Core().greet(who), new Util().greet(who));
    }
}
