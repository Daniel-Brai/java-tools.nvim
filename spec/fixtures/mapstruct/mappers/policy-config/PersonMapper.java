package com.shop;

import org.mapstruct.Mapper;

@Mapper(config = Config.class)
public interface PersonMapper {
    PersonDto to(Person person);
}
