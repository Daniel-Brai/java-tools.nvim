package com.shop;

import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.springframework.stereotype.Component;

@Aspect
@Component
public class LoggingAspect {
    @Before("execution(* com.shop.Sealed.*(..))")
    public void beforeSealed() {
    }

    @Before("execution(* com.shop.Quiet.*(..))")
    public void beforeQuiet() {
    }
}
