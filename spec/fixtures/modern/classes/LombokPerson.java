package com.example.shop;

import lombok.Value;

@Value
class Person {
    String name;
    int age;
}

class PersonNames {

    static String name() {
        return new Person("Alice", 30).name();
    }
}
