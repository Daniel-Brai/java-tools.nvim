package com.example.geometry;

interface Shape {

    double area();
}

record Circle(double radius) implements Shape {

    public double area() {
        return radius * radius * 3;
    }
}

class Square implements Shape {

    public double area() {
        return 1;
    }
}

class ShapeNamer {

    static String kind(Shape shape) {
        return switch (shape) {
            case Circle circle -> "circle";
            case Square square -> "square";
            default -> "other";
        };
    }
}
