package com.acme.io;

import java.io.File;
import java.io.FileReader;
import java.io.FileWriter;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;

public class EncodingFix {

    byte[] encode(String s) {
        return s.getBytes();
    }

    String decode(byte[] bytes) {
        return new String(bytes);
    }

    InputStreamReader reader(InputStream in) {
        return new InputStreamReader(in);
    }

    OutputStreamWriter writer(OutputStream out) {
        return new OutputStreamWriter(out);
    }

    FileReader fileReader(File file) throws java.io.IOException {
        return new FileReader(file);
    }

    FileWriter fileWriter(String name) throws java.io.IOException {
        return new FileWriter(name);
    }
}
