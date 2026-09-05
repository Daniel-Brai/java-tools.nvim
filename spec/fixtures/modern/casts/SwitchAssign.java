package com.example.shop;

class DayNamer {

    static String name(int day) {
        String label;
        switch (day) {
            case 1:
            case 7:
                label = "weekend";
                break;
            case 2:
                label = "monday";
                break;
            default:
                label = "other";
        }
        return label;
    }
}
