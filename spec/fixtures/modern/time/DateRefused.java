package com.example.shop;

import java.util.Date;
import java.util.List;
import java.util.function.Supplier;

class Stamps {

    private Date saved;

    String label() {
        Date d = new Date();
        return "at " + d;
    }

    void show() {
        Date d = new Date();
        System.out.println(d.toString());
    }

    void pass(List<Date> into) {
        Date d = new Date();
        into.add(d);
    }

    Date give() {
        Date d = new Date();
        return d;
    }

    void keep() {
        Date d = new Date();
        saved = d;
    }

    long change(long millis) {
        Date d = new Date();
        d.setTime(millis);
        return d.getTime();
    }

    Supplier<Long> capture() {
        Date d = new Date();
        return () -> d.getTime();
    }

    Runnable inner() {
        final Date d = new Date();
        return new Runnable() {
            @Override
            public void run() {
                System.out.println(d.getTime());
            }
        };
    }

    boolean other(Date given) {
        Date d = new Date();
        return d.before(given);
    }

    boolean brokenPair() {
        Date a = new Date();
        Date b = new Date();
        b.setTime(0);
        return a.before(b);
    }

    int exactSign() {
        Date a = new Date(0);
        Date b = new Date();
        return a.compareTo(b);
    }

    long fromText(String text) {
        Date d = new Date(text);
        return d.getTime();
    }

    long fromDouble(double seconds) {
        Date d = new Date((long) seconds);
        return d.getTime();
    }

    boolean fromField() {
        Date d = saved;
        return d.after(new Date());
    }

    int hash() {
        Date d = new Date();
        return d.hashCode();
    }
}
