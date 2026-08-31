package com.example.shelf;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.Test;

class BookServiceTest {

    @Test
    void shoutsTheTitle() {
        assertThat(new BookService(null).shout("dune")).isEqualTo("DUNE");
    }
}
