package com.example.shop;

import java.util.Date;

class Timing {

    long age(long since) {
        Date start = new Date(since);
        return start.getTime();
    }
}
