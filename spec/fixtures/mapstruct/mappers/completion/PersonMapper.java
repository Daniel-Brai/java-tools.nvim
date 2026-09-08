package com.shop;

import org.mapstruct.Mapper;
import org.mapstruct.Mapping;

@Mapper
public interface PersonMapper {
    @Mapping(target = "", source = "address.")
    PersonDto to(Person person);
}
