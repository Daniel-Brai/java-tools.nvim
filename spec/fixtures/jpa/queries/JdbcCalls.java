package app;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate;

public class JdbcCalls {
    private final JdbcTemplate db;

    void run(NamedParameterJdbcTemplate named) {
        db.query("select * from book", mapper);
        named.update("update book set title = :t", params);
        jdbcClient.sql("select count(*) from book").query(Long.class);
    }
}
