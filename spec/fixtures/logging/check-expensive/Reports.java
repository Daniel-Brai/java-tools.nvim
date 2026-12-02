package com.shop;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

public class Reports {

    private static final Logger log = LoggerFactory.getLogger(Reports.class);

    public void show(Object order, Exception cause) {
        log.debug("Order {}", render(order));
        log.trace("Total {}", total(order, 2));
        log.debug("Name {}", order.toString());
        if (log.isDebugEnabled()) {
            log.debug("Guarded {}", render(order));
        }
        log.debug("Failed {}", render(order), cause);
    }

    String render(Object order) {
        return String.valueOf(order);
    }

    int total(Object order, int factor) {
        return factor;
    }
}
