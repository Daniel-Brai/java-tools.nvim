package demo;

import java.util.Date;

public class Account {
    private final Date opened;
    private int unusedField;

    public boolean sameOwner(String first, String second) {
        return first == second;
    }

    @SuppressWarnings("rawtypes")
    public void pause() {
        try {
            Thread.sleep(1);
        } catch (InterruptedException e) {
        }
    }
}
