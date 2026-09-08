package com.shop;

import org.mapstruct.Mapper;

@Mapper
public interface PersonMapper {
    ItemDto to(Item item);
}
