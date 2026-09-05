package com.example.geometry;

class Point {
    int x;
    int y;

    int x() {
        return x;
    }
}

class PointSummer {

    static int sum(Object value) {
        if (value instanceof Point point) {
            int x = point.x();
            int y = point.y();
            return x + y;
        }
        return 0;
    }
}
