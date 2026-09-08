package com.shop;

import org.mapstruct.Mapper;
import org.mapstruct.Mapping;

@Mapper
public interface PersonMapper {
    @Mapping(target = "fullName", source = "name")
    PersonDto to(Person person);
}
