package com.example.report;

class QueryPrinter {

    static final String SQL = "select *\n"
        + "from orders\n"
        + "where status = \"open\"\n" + more;

    public static void main(String[] args) {
        System.out.print(SQL);
    }
}
