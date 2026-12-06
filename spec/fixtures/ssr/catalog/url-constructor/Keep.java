package com.acme.net;

import java.net.MalformedURLException;
import java.net.URL;
import java.net.URLStreamHandler;

public class LinksKeep {

    URL relative(URL base, String spec) throws MalformedURLException {
        return new URL(base, spec);
    }

    URL withParts(String host) throws MalformedURLException {
        return new URL("https", host, "/index.html");
    }

    URL withHandler(String spec, URLStreamHandler handler) throws MalformedURLException {
        return new URL(null, spec, handler);
    }
}
