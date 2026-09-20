package app;

import jakarta.persistence.Embedded;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.ManyToMany;
import jakarta.persistence.Table;
import java.util.Set;

@Entity
@Table(name = "users")
public class User {
    @Id
    private Long id;

    private String email;

    private String displayName;

    private boolean enabled;

    @ManyToMany
    private Set<Role> roles;

    @Embedded
    private Address address;
}
