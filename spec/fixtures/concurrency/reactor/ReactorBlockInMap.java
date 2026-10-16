package com.example.shop;

import reactor.core.publisher.Mono;

class ProductLoader {

    Mono<String> load(String id) {
        return Mono.empty();
    }

    Mono<String> loadAll(Mono<String> ids) {
        return ids.map(id -> load(id).block());
    }
}
