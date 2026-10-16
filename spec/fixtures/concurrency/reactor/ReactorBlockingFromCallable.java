package com.example.shop;

import reactor.core.publisher.Mono;

class ProductLoader {

    Mono<String> waitForStock() {
        return Mono.fromCallable(() -> {
            Thread.sleep(1);
            return "";
        });
    }
}
