package app;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.ManyToOne;
import lombok.ToString;

@Entity
@ToString
public class OrderWithExcludedToString {
    @Id
    private Long id;

    @ToString.Exclude
    @ManyToOne
    private Customer customer;
}
