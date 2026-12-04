package com.example.shelf;

import java.util.List;

public class Library {

    public static void main(String[] args) {
        Library library = new Library();
        System.out.println(library.titles());
    }

    List<String> titles() {
        return List.of("Dune", "Emma");
    }

    String first() {
        return titles().get(0);
    }
}
