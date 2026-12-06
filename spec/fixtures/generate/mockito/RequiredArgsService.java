package com.acme.shop;

import java.time.Clock;
import java.util.List;
import lombok.NonNull;
import lombok.RequiredArgsConstructor;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

@Service
@RequiredArgsConstructor
public class RequiredArgsService {

    private static final Logger LOG = LoggerFactory.getLogger(RequiredArgsService.class);
    private static final int LIMIT;

    private final OrderRepository orders;
    private final Clock clock = Clock.systemUTC();
    private final List<String> names;
    @NonNull
    private String prefix;
    private int counter;
}
