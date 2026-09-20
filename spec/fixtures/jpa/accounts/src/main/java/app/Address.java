package app;

import jakarta.persistence.Embeddable;

@Embeddable
public class Address {
    private String city;

    private String zipCode;
}
