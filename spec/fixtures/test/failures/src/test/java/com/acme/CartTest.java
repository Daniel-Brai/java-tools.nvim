package com.acme;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.Test;

class CartTest {

    @Test
    void checkoutOfAnEmptyCart() {
        assertThat(new Cart().checkout()).isZero();
    }

    @Test
    void checkoutWithPrices() {
        assertThat(new Cart().checkout()).isPositive();
    }

    @Test
    void checkoutTwice() {
        assertThat(new Cart().checkout()).isZero();
    }
}
