package com.example.geometry;

sealed interface Shape permits Circle, Square {}

record Circle(double radius) implements Shape {}

record Square(double side) implements Shape {}

class AreaCalculator {

    static double area(Object shape) {
        if (shape instanceof Circle circle) {
            return circle.radius() * circle.radius() * 3;
        } else if (shape instanceof Square square) {
            return square.side() * square.side();
        } else {
            return 0;
        }
    }
}
