package com.example.shelf;

import org.springframework.stereotype.Service;

@Service
public class BookService {

    private final BookRepository books;

    public BookService(BookRepository books) {
        this.books = books;
    }

    public long count() {
        return books.count();
    }

    public String shout(String title) {
        return title.toUpperCase();
    }
}
