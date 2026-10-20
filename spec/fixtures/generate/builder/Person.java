import java.util.ArrayList;
import java.util.List;

public class Person {
    private static int count;
    private final String name;
    private int age;
    private final List<String> tags = new ArrayList<>();

    public String toString() {
        return name + " " + age + " " + tags;
    }
}
