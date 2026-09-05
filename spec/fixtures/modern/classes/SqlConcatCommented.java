package com.example.report;

class QueryPrinter {

    static final String SQL = "select *\n"
        + "from orders\n" // table
        + "where status = \"open\"\n";

    public static void main(String[] args) {
        System.out.print(SQL);
    }
}
