package com.shop;

import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.springframework.stereotype.Component;

@Aspect
@Component
public class LoggingAspect {
    @Before("execution(* com.shop.OrderService.nothing(..))")
    public void typo() {
    }

    @Before("execution(* org.lib.Base.*(..))")
    public void library() {
    }

    @Before("execution(* com.shop.OrderService.cancel(..))")
    public void fine() {
    }
}
