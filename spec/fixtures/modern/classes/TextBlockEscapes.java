package com.example.report;

class ReceiptPrinter {

    public static void main(String[] args) {
        String receipt = "a  \n" + "\tb\\c\n" + "it's \"q\"\n" + "\n" + "end";
        System.out.print(receipt);
    }
}
