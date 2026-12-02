    void m@N@(String a, int b, Exception e) {
        log.info("Hello " + a + " for " + b);
        log.debug("Value {}", render(a, b));
        log.warn("Failed {}", a, e);
        System.out.println("x" + a);
    }

