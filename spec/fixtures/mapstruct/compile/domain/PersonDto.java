package com.shop;

public class PersonDto {
    private Long id;

    private String fullName;

    private String name;

    private AddressDto addr;

    public Long getId() {
        return id;
    }

    public void setId(Long id) {
        this.id = id;
    }

    public String getFullName() {
        return fullName;
    }

    public void setFullName(String fullName) {
        this.fullName = fullName;
    }

    public void setName(String name) {
        this.name = name;
    }

    public AddressDto getAddr() {
        return addr;
    }

    public void setAddr(AddressDto addr) {
        this.addr = addr;
    }

    public String getReadOnly() {
        return "r";
    }
}
