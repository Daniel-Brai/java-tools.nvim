package app;

import jakarta.persistence.Entity;
import jakarta.persistence.OneToMany;
import java.util.List;
import lombok.Data;

@Entity
@Data
public final class Bad {
    private String name;

    @OneToMany(mappedBy = "owner")
    private List<Item> items;

    public Bad(String name) {
    }
}
