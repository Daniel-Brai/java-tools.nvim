package com.acme.shop;

import lombok.Data;
import lombok.NoArgsConstructor;

@Data
@NoArgsConstructor
public class DataNoArgs {

    private final OrderRepository orders = null;
    private String prefix;
}
