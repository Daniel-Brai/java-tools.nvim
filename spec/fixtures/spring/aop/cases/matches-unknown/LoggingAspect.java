package com.shop;

import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.springframework.stereotype.Component;

@Aspect
@Component
public class LoggingAspect {
    @Before("within(org.lib.Other+)")
    public void viaLibrary() {
    }

    @Before("within(com.shop.Helper+)")
    public void viaProject() {
    }

    @Before("within(org.other..*)")
    public void elsewhere() {
    }
}
