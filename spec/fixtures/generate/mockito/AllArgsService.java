package com.acme.shop;

import java.time.Clock;
import lombok.AllArgsConstructor;
import org.springframework.stereotype.Service;

@Service
@AllArgsConstructor
public class AllArgsService {

    private static final int LIMIT = 5;

    private final OrderRepository orders;
    private final Clock clock = Clock.systemUTC();
    private String prefix;
    private int counter = 0;
    private Clock other;
}
