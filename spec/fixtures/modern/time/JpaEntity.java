package com.example.shop;

import java.util.Date;

import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Temporal;
import jakarta.persistence.TemporalType;

@Entity
class Order {

    @Id
    private Long id;

    @Temporal(TemporalType.TIMESTAMP)
    private Date created;

    boolean isOld(long limit) {
        Date c = created;
        return c.getTime() < limit;
    }
}
