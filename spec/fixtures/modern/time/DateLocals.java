package com.example.shop;

import java.util.Date;

class Timing {

    long age(long since) {
        Date start = new Date(since);
        return start.getTime();
    }

    boolean isLater(long millis) {
        Date a = new Date(millis);
        Date b = new Date();
        return a.before(b) || b.after(a) || a.equals(b);
    }

    boolean late(long deadline) {
        Date due = new Date(deadline);
        Date now = new Date();
        return now.compareTo(due) > 0;
    }

    long now() {
        final Date d = new Date();
        return d.getTime();
    }
}
