package com.shop;

import org.mapstruct.Mapper;
import org.mapstruct.Mapping;

@Mapper
public interface PersonMapper {
    @Mapping(target = "fullName", source = "nme")
    PersonDto to(Person person);
}
