package com.example.shop;

import java.text.ParseException;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.TimeZone;

class Parsers {

    private static final SimpleDateFormat PARSED = new SimpleDateFormat("yyyy-MM-dd");

    private static final SimpleDateFormat ZONED = new SimpleDateFormat("yyyy-MM-dd");

    private static final SimpleDateFormat STRICT = new SimpleDateFormat("yyyy-MM-dd");

    private static final SimpleDateFormat SHARED = new SimpleDateFormat("yyyy-MM-dd");

    private static final SimpleDateFormat LOCALIZED = new SimpleDateFormat("yyyy-MM-dd", Locale.GERMANY);

    private static final SimpleDateFormat DYNAMIC = new SimpleDateFormat(System.getProperty("pattern"));

    private static final SimpleDateFormat QUALIFIED = new SimpleDateFormat("yyyy-MM-dd");

    public static final SimpleDateFormat EXPOSED = new SimpleDateFormat("yyyy-MM-dd");

    static final SimpleDateFormat PACKAGE = new SimpleDateFormat("yyyy-MM-dd");

    Date parse(String text) throws ParseException {
        return PARSED.parse(text);
    }

    String zoned(Date at) {
        ZONED.setTimeZone(TimeZone.getTimeZone("UTC"));
        return ZONED.format(at);
    }

    String strict(Date at) {
        STRICT.setLenient(false);
        return STRICT.format(at);
    }

    SimpleDateFormat shared() {
        return SHARED;
    }

    String localized(Date at) {
        return LOCALIZED.format(at);
    }

    String dynamic(Date at) {
        return DYNAMIC.format(at);
    }

    String exposed(Date at) {
        return EXPOSED.format(at) + PACKAGE.format(at);
    }

    String unknown(Object value) {
        SimpleDateFormat f = new SimpleDateFormat("yyyy");
        return f.format(value);
    }

    String applied(Date at) {
        SimpleDateFormat f = new SimpleDateFormat("yyyy");
        f.applyPattern("yy");
        return f.format(at);
    }

    Object cloned(Date at) {
        SimpleDateFormat f = new SimpleDateFormat("yyyy");
        return f.clone();
    }

    String qualified(Date at) {
        return QUALIFIED.format(at) + Parsers.QUALIFIED.format(at);
    }
}
