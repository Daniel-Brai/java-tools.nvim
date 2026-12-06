package com.acme.checks;

public class ChecksKeep {

    boolean sameValue(int a) {
        if (a > 3) {
            return true;
        } else {
            return true;
        }
    }

    boolean otherReturn(int a) {
        if (a > 3) {
            return true;
        }
        return a == 0;
    }

    boolean moreThanReturn(int a) {
        if (a > 3) {
            log();
            return true;
        }
        return false;
    }

    boolean afterAnElse(int a, int b) {
        if (b > 3) {
            count++;
        } else if (a > 3) {
            return true;
        }
        return false;
    }

    boolean bodyOfAnIf(int a, boolean ready) {
        if (ready)
            if (a > 3) return true;
        return false;
    }

    boolean elseIfChain(int a) {
        if (a < 0) {
            return false;
        } else if (a > 3) {
            return true;
        }
        return false;
    }

    boolean wrapper(Boolean flag) {
        return flag == true;
    }

    boolean wrapperFalse(Boolean flag) {
        return flag == false;
    }

    boolean notABoolean(int count) {
        return count == 1;
    }

    boolean negatedInOperand(boolean a, boolean b) {
        return !a == false || b;
    }
}
