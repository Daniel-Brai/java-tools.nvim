class Importer {

    void run() {
        try {
            read();
            if (ready) {
                write();
            } else {
                skip();
            }
        } catch (IOException e) {
        }
        try {
            close();
        } catch (Exception e) {
            log(e);
        }
    }
}
