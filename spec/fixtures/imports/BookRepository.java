package com.example.bookshelf.repository;

public interface BookRepository {

    List<Book> findByAuthorContaining(String author);

    @Query("select b from Book b where b.title = :title")
    List<Book> byTitle(String title);
}
