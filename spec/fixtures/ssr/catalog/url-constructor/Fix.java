package com.acme.net;

import java.io.IOException;
import java.io.InputStream;
import java.net.MalformedURLException;
import java.net.URL;

public class LinksFix {

    URL parse(String spec) throws MalformedURLException {
        return new URL(spec);
    }

    InputStream open(String spec) throws IOException {
        return new URL("https://" + spec).openStream();
    }
}
