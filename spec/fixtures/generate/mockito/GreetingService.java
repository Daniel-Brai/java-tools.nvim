package com.acme.shop;

import org.springframework.stereotype.Service;

@Service
public class GreetingService {

    public GreetingService() {
    }

    public String greet(String name) {
        return "Hello " + name;
    }
}
