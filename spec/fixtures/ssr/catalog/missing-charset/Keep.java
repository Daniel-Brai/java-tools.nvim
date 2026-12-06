package com.acme.io;

import java.io.FileReader;
import java.io.FileWriter;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.nio.charset.StandardCharsets;

public class EncodingKeep {

    byte[] explicit(String s) {
        return s.getBytes(StandardCharsets.UTF_8);
    }

    String decode(byte[] bytes, int length) {
        return new String(bytes, 0, length, StandardCharsets.UTF_8);
    }

    InputStreamReader reader(InputStream in) {
        return new InputStreamReader(in, StandardCharsets.ISO_8859_1);
    }

    OutputStreamWriter writer(OutputStream out) {
        return new OutputStreamWriter(out, "UTF-16");
    }

    FileReader fileReader(String name) throws java.io.IOException {
        return new FileReader(name, StandardCharsets.UTF_8);
    }

    FileWriter fileWriter(String name) throws java.io.IOException {
        return new FileWriter(name, true);
    }
}
