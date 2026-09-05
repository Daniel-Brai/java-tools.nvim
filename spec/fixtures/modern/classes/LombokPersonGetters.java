package com.example.shop;

import lombok.Value;

@Value
class Person {
    String name;

    String twice() {
        return getName() + getName();
    }
}
