package com.example.web;

class UserContext {

    static final ThreadLocal<String> USER = new ThreadLocal<>();

    void handle() {
        USER.set("alice");
        try {
            System.out.println(USER.get());
        } finally {
            USER.remove();
        }
    }
}
