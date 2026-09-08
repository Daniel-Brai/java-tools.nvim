package com.shop;

import org.mapstruct.Mapper;
import org.mapstruct.Mapping;

@Mapper
public interface PersonMapper {
    @Mapping(target = "fullName", source = "street")
    @Mapping(target = "id", source = "person.id")
    PersonDto to(Person person, Address home);
}
