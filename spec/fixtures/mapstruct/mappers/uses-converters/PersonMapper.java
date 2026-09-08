package com.shop;

import org.mapstruct.Mapper;

@Mapper(uses = Converters.class)
public interface PersonMapper {
    ItemDto to(Item item);
}
