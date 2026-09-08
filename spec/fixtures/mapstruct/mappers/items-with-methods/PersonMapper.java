package com.shop;

import java.util.List;
import org.mapstruct.Mapper;

@Mapper
public interface PersonMapper {
    ItemDto to(Item item);

    Address place(String label);

    String places(List<Address> addresses);
}
