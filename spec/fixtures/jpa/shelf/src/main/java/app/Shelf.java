package app;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.OneToMany;
import java.util.List;

@Entity
public class Shelf {
    @Id
    private Long id;

    private String name;

    @OneToMany(mappedBy = "shelf")
    private List<Book> books;
}
