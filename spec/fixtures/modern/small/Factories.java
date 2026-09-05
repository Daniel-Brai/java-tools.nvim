package com.example.shop;

import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;

class Defaults {

    static final List<String> COLORS = Collections.unmodifiableList(Arrays.asList("red", "green"));
    static final List<String> SIZES = Collections.singletonList("large");
    static final Map<String, Integer> LIMITS = Collections.singletonMap("max", 1);
}
