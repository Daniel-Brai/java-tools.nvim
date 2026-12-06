package com.acme.checks;

public class ChecksFix {

    boolean braces(int a) {
        if (a > 3) {
            return true;
        } else {
            return false;
        }
    }

    boolean noBraces(String s) {
        if (s.isEmpty()) return true; else return false;
    }

    boolean fallsThrough(int a, int b) {
        if (a > 3 && b < 2) {
            return true;
        }
        return false;
    }

    boolean fallsThroughNoBraces(int a) {
        if (a > 3) return true;
        return false;
    }

    boolean invertedCall(String s) {
        if (s.isEmpty()) {
            return false;
        } else {
            return true;
        }
    }

    boolean invertedOperator(int a) {
        if (a > 3) {
            return false;
        } else {
            return true;
        }
    }

    boolean invertedNegation(String s) {
        if (!s.isEmpty()) {
            return false;
        } else {
            return true;
        }
    }

    boolean invertedNegatedOperator(int a, int b) {
        if (!(a > 3) && b < 2) return false; else return true;
    }

    boolean invertedFallsThrough(int a) {
        if (a > 3) {
            return false;
        }
        return true;
    }

    boolean invertedFallsThroughCall(String s) {
        if (s.isEmpty()) return false;
        return true;
    }

    boolean compare(boolean ready, boolean done) {
        return ready == true && done == false;
    }
}
