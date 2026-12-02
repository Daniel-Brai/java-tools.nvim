package com.shop;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

public class Orders {

    private static final Logger log = LoggerFactory.getLogger(Orders.class);

    public void place(String customer, int quantity) {
        log.info("Order from " + customer + " for " + quantity + " items");
        log.warn(String.format("Customer %s ordered %d", customer, quantity));
        log.debug("Placed " + quantity);
        log.info("Tag " + customer.trim().toUpperCase());
        log.info("Total: " + (quantity + 1));
        log.info("Static " + "text");
        log.info(String.format("Price %.2f", 1.5));
    }
}
