package app;

import org.springframework.data.repository.RepositoryDefinition;

@RepositoryDefinition(domainClass = Book.class, idClass = Long.class)
public interface AuditRepository {
    Book findByTitle(String title);
}
