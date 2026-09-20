package app;

import java.util.List;
import org.springframework.data.jpa.repository.Query;

public interface UserRepository {
    @Query("select u " +
            "from User u")
    List<User> all();
}
