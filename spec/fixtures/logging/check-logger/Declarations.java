package com.shop;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

class Copied {

    public static final Logger log = LoggerFactory.getLogger(Other.class);
}

class Loose {

    Logger log = LoggerFactory.getLogger(Loose.class);
}

class PerInstance {

    protected final Logger log = LoggerFactory.getLogger(getClass());
}

class Fine {

    private static final Logger log = LoggerFactory.getLogger(Fine.class);
}

class Other {
}
