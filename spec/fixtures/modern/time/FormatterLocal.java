package com.example.shop;

import java.text.SimpleDateFormat;
import java.util.Date;

class Stamps {

    String stamp(Date at) {
        SimpleDateFormat f = new SimpleDateFormat("EEE, d MMM yyyy HH:mm:ss.SSS z 'local'");
        return f.format(at);
    }
}
