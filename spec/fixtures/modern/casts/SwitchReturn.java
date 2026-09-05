package com.example.shop;

class RoomPlanner {

    static int seats(String kind) {
        switch (kind) {
            case "single":
                return 1;
            case "double":
                return 2;
            default:
                throw new IllegalArgumentException(kind);
        }
    }
}
