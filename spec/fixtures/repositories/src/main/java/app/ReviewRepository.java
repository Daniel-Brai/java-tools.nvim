package app;

import org.springframework.data.mongodb.repository.Query;
import org.springframework.data.mongodb.repository.ReactiveMongoRepository;
import reactor.core.publisher.Flux;

public interface ReviewRepository extends ReactiveMongoRepository<Review, String> {
    @Query("{ 'stars': { $gte: ?0 } }")
    Flux<Review> findByStarsAtLeast(int stars);
}
