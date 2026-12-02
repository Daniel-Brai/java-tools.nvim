package com.shop;

import java.io.IOException;

public class Reporter {

    private final String name;

    public Reporter(String name) {
        this.name = name;
    }

    public void report(int count) {
        System.out.println("Report " + name + ": " + count);
        System.err.println("Failed to report");
        System.out.printf("%s has %d%n", name, count);

        try {
            send();
        } catch (IOException e) {
            e.printStackTrace();
        }
    }

    void send() throws IOException {
    }

    public static void main(String[] args) {
        System.out.println("usage: reporter NAME");
    }
}
