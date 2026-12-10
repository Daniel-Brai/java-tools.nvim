import java.math.BigDecimal;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.SQLException;
import java.sql.Statement;
import java.sql.Timestamp;
import java.sql.Types;

import javax.sql.DataSource;

import org.h2.jdbcx.JdbcDataSource;

/**
 * Stands in for Hibernate: a logical connection with an access, a provider and a factory
 * shaped like Hibernate's, so the capture installs on it the way a logpoint would.
 *
 * Usage: Harness datasource|provider port:token:packages
 */
public class Harness {

    public interface ConnectionProvider {
        Connection getConnection() throws SQLException;

        void closeConnection(Connection c) throws SQLException;
    }

    static final class DataSourceProvider implements ConnectionProvider {
        DataSource dataSource;

        public Connection getConnection() throws SQLException {
            return dataSource.getConnection();
        }

        public void closeConnection(Connection c) throws SQLException {
            c.close();
        }
    }

    static final class UrlProvider implements ConnectionProvider {
        final String url;

        UrlProvider(String url) {
            this.url = url;
        }

        public Connection getConnection() throws SQLException {
            return DriverManager.getConnection(url, "sa", "");
        }

        public void closeConnection(Connection c) throws SQLException {
            c.close();
        }
    }

    static final class Factory {
        ConnectionProvider provider;
    }

    static final class Owner {
        final Factory factory;

        Owner(Factory factory) {
            this.factory = factory;
        }

        public Factory getFactory() {
            return factory;
        }
    }

    static final class Access {
        ConnectionProvider connectionProvider;

        Owner owner;
    }

    static final class Logical {
        Access access;

        Connection physicalConnection;

        public Access getJdbcConnectionAccess() {
            return access;
        }
    }

    public static void main(String[] args) throws Exception {
        String url = "jdbc:h2:mem:harness;DB_CLOSE_DELAY=-1";
        JdbcDataSource h2 = new JdbcDataSource();
        h2.setURL(url);
        h2.setUser("sa");

        Factory factory = new Factory();
        ConnectionProvider original;

        if (args[0].equals("datasource")) {
            DataSourceProvider p = new DataSourceProvider();
            p.dataSource = h2;
            original = p;
        } else {
            original = new UrlProvider(url);
        }

        factory.provider = original;

        Access access = new Access();
        access.connectionProvider = original;
        access.owner = new Owner(factory);

        Logical logical = new Logical();
        logical.access = access;
        logical.physicalConnection = original.getConnection();

        System.out.println(JavaToolsCapture.install(logical, args[1]));
        System.out.flush();

        run(factory.provider);
        System.out.println("ran");
        System.out.flush();

        // Neovim says stop; the capture then puts every field back and clears its property last.
        long until = System.currentTimeMillis() + 20_000;

        while (System.getProperty("java-tools.capture") != null && System.currentTimeMillis() < until) {
            Thread.sleep(20);
        }

        boolean restored = original instanceof DataSourceProvider
                ? ((DataSourceProvider) original).dataSource == h2
                : factory.provider == original;
        System.out.println("restored " + restored);
    }

    private static void run(ConnectionProvider provider) throws Exception {
        Connection c = provider.getConnection();
        c.setAutoCommit(false);

        try (Statement s = c.createStatement()) {
            s.execute("create table book (id int primary key, title varchar(100), price decimal(8,2), "
                    + "added timestamp, cover varbinary(16))");
        }

        try (PreparedStatement p = c.prepareStatement("insert into book values (?, ?, ?, ?, ?)")) {
            p.setInt(1, 1);
            p.setString(2, "It's here");
            p.setBigDecimal(3, new BigDecimal("12.50"));
            p.setTimestamp(4, Timestamp.valueOf("2026-12-10 09:30:00"));
            p.setNull(5, Types.VARBINARY);
            p.executeUpdate();
        }

        c.commit();

        try (PreparedStatement p = c.prepareStatement("select title from book where id = ?")) {
            for (int id = 1; id <= 3; id++) {
                p.setInt(1, id);
                p.executeQuery().close();
            }
        }

        try (PreparedStatement p = c.prepareStatement("insert into book (id, title, cover) values (?, ?, ?)")) {
            for (int id = 2; id <= 4; id++) {
                p.setInt(1, id);
                p.setString(2, "Book " + id);
                p.setBytes(3, new byte[] { (byte) 0xCA, (byte) 0xFE });
                p.addBatch();
            }

            p.executeBatch();
        }

        c.rollback();

        try (Statement s = c.createStatement()) {
            s.executeQuery("select nope from book");
        } catch (SQLException expected) {
            // Recorded with its error.
        }

        try (Statement s = c.createStatement()) {
            // No SQL reaches executeBatch, which once made the recorder throw into the app.
            s.addBatch("insert into book (id, title) values (10, 'a')");
            s.addBatch("insert into book (id, title) values (11, 'b')");
            System.out.println("batch " + s.executeBatch().length);
        }

        c.commit();
        provider.closeConnection(c);
    }
}
