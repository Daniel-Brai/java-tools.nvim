package com.example.shelf;

import java.util.List;

public class Inventory {

    public static void main(String[] args) {
        int copies = 3;
        String title = "Dune";
        int total = restock(copies, title);
        System.out.println(title + " total " + total);
    }

    static int restock(int copies, String title) {
        List<String> titles = List.of(title);
        return copies * 2 + titles.size();
    }
}
