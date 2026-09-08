package com.shop;

import org.mapstruct.Mapper;
import org.mapstruct.Mapping;

@Mapper
public interface PersonMapper {
    @Mapping(target = "readOnly", source = "name")
    PersonDto readOnly(Person person);

    @Mapping(target = "addr.nope", source = "name")
    PersonDto nestedTarget(Person person);

    OrderDto mismatch(Order order);
}
