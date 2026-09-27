package com.shop;

import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;

@Aspect
public class Plain {
    @Before("execution(* *(..))")
    public void trace() {
    }
}
