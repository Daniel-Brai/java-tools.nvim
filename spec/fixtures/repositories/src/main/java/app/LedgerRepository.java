package app;

import org.springframework.data.r2dbc.repository.Query;
import org.springframework.data.r2dbc.repository.R2dbcRepository;

public interface LedgerRepository extends R2dbcRepository<Book, Long> {
    @Query("select * from book where title = :title")
    Book byTitle(String title);
}
