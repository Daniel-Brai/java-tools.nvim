package com.example.shop;

import java.util.Calendar;

class Birthdays {

    boolean isNewYear() {
        Calendar today = Calendar.getInstance();
        return today.get(Calendar.MONTH) == Calendar.JANUARY && today.get(Calendar.DAY_OF_MONTH) == 1;
    }

    int sundayFirst() {
        Calendar c = Calendar.getInstance();
        return 2 * c.get(Calendar.MONTH) + c.get(Calendar.DAY_OF_WEEK);
    }

    int nextMonth() {
        Calendar c = Calendar.getInstance();
        return 3 * c.get(Calendar.MONTH) + 1;
    }

    int plusProduct() {
        Calendar c = Calendar.getInstance();
        return c.get(Calendar.MONTH) + 1 * 2;
    }
}
