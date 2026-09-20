package app;

import org.springframework.jdbc.core.JdbcTemplate;

public class ConstantSql {
    private JdbcTemplate jdbc;

    void run() {
        jdbc.query(SQL, mapper);
    }
}
