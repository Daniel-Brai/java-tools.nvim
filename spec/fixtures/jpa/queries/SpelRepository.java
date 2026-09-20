package app;

import java.util.List;
import org.springframework.data.jpa.repository.Query;

public interface RoleRepository {
    @Query("select r from Role r where r.name = :#{#na")
    List<Role> findNamed(String name);
}
