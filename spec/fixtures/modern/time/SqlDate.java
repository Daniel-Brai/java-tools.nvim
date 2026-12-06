package com.example.shop;

import java.sql.Date;

class Birthday {

    long millis() {
        return new Date().getTime();
    }

    long local(long since) {
        Date d = new Date(since);
        return d.getTime();
    }
}
