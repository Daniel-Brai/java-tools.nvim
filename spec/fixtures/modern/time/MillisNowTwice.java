package com.example.shop;

import java.util.Date;

class Clock {

    long elapsed() {
        return new Date().getTime() - new Date().getTime();
    }
}
