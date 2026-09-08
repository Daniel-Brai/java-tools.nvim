package com.shop;

import org.mapstruct.Mapper;
import org.mapstruct.Mapping;

@Mapper
public interface PersonMapper {
    PersonDto unmapped(Person person);

    @Mapping(target = "fulName", source = "name")
    PersonDto badTarget(Person person);

    @Mapping(target = "fullName", source = "nme")
    PersonDto badSource(Person person);

    @Mapping(target = "fullName", source = "address.stret")
    PersonDto badNested(Person person);

    @Mapping(target = "fullName", source = "street")
    PersonDto noParameter(Person person, Address home);

    PersonDto shared(Person person, Pair pair);
}
