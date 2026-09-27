package com.shop;

import org.aspectj.lang.JoinPoint;
import org.aspectj.lang.annotation.AfterReturning;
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

    @AfterReturning(pointcut = "execution(* *(..))", returning = "result")
    public void done(JoinPoint joinPoint, Object result) {
    }

    @Before("X")
    public void trace() {
    }
}
