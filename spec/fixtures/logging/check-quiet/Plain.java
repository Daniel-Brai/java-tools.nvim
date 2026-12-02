package com.shop;

public class Plain {

    public void work(int count) {
        System.out.println("Report " + count);
        new Exception().printStackTrace();
    }
}
