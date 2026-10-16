package com.example.shop;

import reactor.core.publisher.Mono;
import reactor.core.scheduler.Schedulers;

class ProductLoader {

    Mono<String> load(String id) {
        return Mono.empty();
    }

    Mono<String> waitForStock() {
        return Mono.fromCallable(() -> {
            Thread.sleep(1);
            return "";
        }).subscribeOn(Schedulers.boundedElastic());
    }

    String loadNow() {
        return load("first").block();
    }
}
