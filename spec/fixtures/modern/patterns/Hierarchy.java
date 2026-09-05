package com.example.geometry;

interface Shape {

    double area();

    String name();
}

record Circle(double radius) implements Shape {

    public double area() {
        return radius * radius * 3;
    }

    public String name() {
        return "circle";
    }
}

class Square implements Shape {

    public double area() {
        return 1;
    }

    public String name() {
        return "square";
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
