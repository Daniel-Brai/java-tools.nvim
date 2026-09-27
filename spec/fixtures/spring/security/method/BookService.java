package app;

import org.springframework.security.access.annotation.Secured;
import org.springframework.security.access.prepost.PreAuthorize;

public class BookService {
    @PreAuthorize("isAuthenticated()")
    void find() {
    }

    @Secured("ROLE_A")
    void remove() {
    }
}
