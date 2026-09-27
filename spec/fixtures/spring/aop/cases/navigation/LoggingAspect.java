package com.shop;

import org.aspectj.lang.JoinPoint;
import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.aspectj.lang.annotation.Pointcut;
import org.springframework.stereotype.Component;

@Aspect
@Component
public class LoggingAspect {
    @Pointcut("execution(* com.shop.OrderService.*(..))")
    public void orders() {
    }

    @Before("orders() && args(Long)")
    public void before(JoinPoint joinPoint) {
    }
}
