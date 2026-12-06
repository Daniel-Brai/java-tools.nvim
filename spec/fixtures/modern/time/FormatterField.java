package com.example.shop;

import java.text.SimpleDateFormat;
import java.util.Date;

class Receipts {

    private static final SimpleDateFormat DAY = new SimpleDateFormat("yyyy-MM-dd");

    String today() {
        return DAY.format(new Date());
    }

    String of(Date issued) {
        return "Issued " + DAY.format(issued);
    }
}
