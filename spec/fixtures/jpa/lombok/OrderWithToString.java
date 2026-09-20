package app;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.ManyToOne;
import lombok.ToString;

@Entity
@ToString
public class OrderWithToString {
    @Id
    private Long id;

    @ManyToOne
    private Customer customer;
}
