package com.acme.library;

import java.io.IOException;
import java.util.List;
import java.util.Optional;

public class Library<T extends Book> implements Catalog {

    private final List<T> books;

    public Library(List<T> books, String name) throws IOException {
        this.books = books;
    }

    public <U> Library(U seed, List<T> books) {
        this.books = books;
    }

    public <E extends Comparable<E>, K> E max(List<E> xs, K key) throws IOException {
        return xs.get(0);
    }

    public Optional<T> find(String title, int edition) throws IOException, InterruptedException {
        return Optional.empty();
    }

    public void shelve(T book) {
    }

    @Override
    public int size() {
        return books.size();
    }

    /**
     * Counts the books.
     */
    public int count() {
        return books.size();
    }

    /// Counts the lent books.
    public int lent() {
        return 0;
    }

    /* Not a doc comment. */
    @Deprecated
    public String label() {
        return "library";
    }

    public record Loan(Book book, String member) {
    }
}
