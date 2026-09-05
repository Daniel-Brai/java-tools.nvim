package com.example.shop;

import java.util.List;
import java.util.stream.Collectors;

import reactor.core.publisher.Flux;

class NameService {

    Flux<String> stream;

    static int count(List<String> names) {
        return names.stream().map(String::trim).collect(Collectors.toList()).size();
    }

    static String first(List<String> names) {
        List<String> filled = names.stream().filter(name -> !name.isEmpty()).collect(Collectors.toList());
        for (String name : filled) {
            System.out.println(name);
        }
        return filled.get(0) + filled.size();
    }
}
