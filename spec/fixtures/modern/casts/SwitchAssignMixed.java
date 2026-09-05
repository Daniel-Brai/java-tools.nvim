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
                return "monday";
            default:
                label = "other";
        }
        return label;
    }
}
