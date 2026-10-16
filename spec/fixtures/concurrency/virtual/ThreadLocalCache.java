package com.example.web;

class SessionCache {

    static final ThreadLocal<Object> CACHE = ThreadLocal.withInitial(Object::new);

    void start() {
        Thread.startVirtualThread(() -> {});
    }
}
