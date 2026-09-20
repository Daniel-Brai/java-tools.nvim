package app;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import lombok.Data;

@Entity
@Data
public class PersonWithData {
    @Id
    private Long id;

    private String name;
}
