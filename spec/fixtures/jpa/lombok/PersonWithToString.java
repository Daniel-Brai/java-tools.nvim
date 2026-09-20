package app;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import lombok.ToString;

@Entity
@ToString
public class PersonWithToString {
    @Id
    private Long id;

    private String name;
}
