package com.shop;

import org.mapstruct.Mapper;

@Mapper
public interface PersonMapper {
    PersonDto to(Address address);
}
