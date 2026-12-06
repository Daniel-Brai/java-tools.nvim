package com.example.shop;

import java.util.Calendar;
import java.util.Date;
import java.util.Locale;
import java.util.TimeZone;
import java.util.function.IntSupplier;

class Schedules {

    int added() {
        Calendar c = Calendar.getInstance();
        c.add(Calendar.DAY_OF_MONTH, 1);
        return c.get(Calendar.DAY_OF_MONTH);
    }

    int set() {
        Calendar c = Calendar.getInstance();
        c.set(Calendar.YEAR, 2000);
        return c.get(Calendar.YEAR);
    }

    Date asDate() {
        Calendar c = Calendar.getInstance();
        return c.getTime();
    }

    int zoned() {
        Calendar c = Calendar.getInstance(TimeZone.getTimeZone("UTC"));
        return c.get(Calendar.HOUR_OF_DAY);
    }

    int localized() {
        Calendar c = Calendar.getInstance(Locale.GERMANY);
        return c.get(Calendar.YEAR);
    }

    int other() {
        Calendar c = Calendar.getInstance();
        return c.get(Calendar.WEEK_OF_YEAR);
    }

    int variable(int field) {
        Calendar c = Calendar.getInstance();
        return c.get(field);
    }

    Calendar escapes() {
        Calendar c = Calendar.getInstance();
        return c;
    }

    IntSupplier captured() {
        Calendar c = Calendar.getInstance();
        return () -> c.get(Calendar.YEAR);
    }

    int millis() {
        Calendar c = Calendar.getInstance();
        return (int) c.getTimeInMillis();
    }

    int gregorian() {
        Calendar c = new java.util.GregorianCalendar();
        return c.get(Calendar.YEAR);
    }
}
