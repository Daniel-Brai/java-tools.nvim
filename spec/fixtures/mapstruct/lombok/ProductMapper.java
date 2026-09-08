package com.shop;

import org.mapstruct.Mapper;

@Mapper
public interface ProductMapper {
    ProductSummary to(Product product);
}
