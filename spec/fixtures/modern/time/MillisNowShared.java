package com.example.shop;

import java.util.Date;

class Clock {

    private Date created = new Date();

    long age() {
        return new Date().getTime() - created.getTime();
    }
}
