package com.example.shop;

import java.sql.Date;
import java.text.SimpleDateFormat;

class Receipts {

    private static final SimpleDateFormat DAY = new SimpleDateFormat("yyyy-MM-dd");

    String of(Date issued) {
        return DAY.format(issued);
    }
}
