package com.shop;

import org.mapstruct.Mapper;

@Mapper(uses = Unknown.class)
public interface PersonMapper {
    ItemDto to(Item item);
}
