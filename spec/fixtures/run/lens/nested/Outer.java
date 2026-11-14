package com.example.shelf;

public class Outer {

    public static void main(String[] args) {
        System.out.println("outer");
    }

    static class Tool {

        public static void main(String[] args) {
            System.out.println("tool");
        }
    }

    class Inner {

        public static void main(String[] args) {
            System.out.println("inner");
        }
    }
}
