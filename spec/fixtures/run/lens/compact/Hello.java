String greeting(String who) {
    String text = "hello " + who;
    return text;
}

void main() {
    int n = 3;
    String message = greeting("compact");
    IO.println(message + " " + n);
}
