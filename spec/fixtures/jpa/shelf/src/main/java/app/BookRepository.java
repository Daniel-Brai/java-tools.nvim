package app;

import java.util.List;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public interface BookRepository extends JpaRepository<Book, Long> {
    @Query("select b from Book b where b.author = :author and b.year > :since")
    List<Book> byAuthor(@Param("author") String author, @Param("since") int since);

    List<Book> findByAuthorContainingAndYearGreaterThan(String author, int year);

    List<Book> findByTitleStartingWithIgnoreCaseOrderByYearDesc(String title);

    List<Book> findByShelfNameOrAuthorAndYearBetween(String shelf, String author, int from, int to);

    List<Book> findByPublisher(String publisher);

    void deleteByAuthor(String author);

    @Query("select b from Book b order by b.title")
    List<Book> ordered();

    @Query(value = "select * from book", nativeQuery = true)
    List<Book> everything();
}
