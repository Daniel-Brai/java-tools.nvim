public class PointBoxPrinter {

    public static void main(String[] args) {
        System.out.println(
            Point.builder().x(1).y(2).build() + " " + Box.<Integer>builder().value(7).build().get());
    }
}
