package com.example.shop;

import org.springframework.jdbc.core.JdbcTemplate;

import reactor.core.publisher.Flux;

class ProductLoader {

    JdbcTemplate jdbc;

    Flux<String> loadAll(Flux<String> ids) {
        return ids.map(id -> jdbc.queryForObject(id));
    }
}
