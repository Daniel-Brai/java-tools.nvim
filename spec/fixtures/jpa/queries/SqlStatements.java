package app;

import org.springframework.test.context.jdbc.Sql;

@Sql(statements = { "delete from book", "insert into book(id) values (1)" })
class BookRepositoryTest {
}
