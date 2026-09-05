package com.example.geometry;

record Point(int x, int y) {}

class PointSummer {

    static int sum(Object value) {
        if (value instanceof Point point) {
            int x = point.x();
            return x + 1;
        }
        return 0;
    }
}
