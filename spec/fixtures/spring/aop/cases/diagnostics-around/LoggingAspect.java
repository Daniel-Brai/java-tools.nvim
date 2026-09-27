package com.shop;

import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.springframework.stereotype.Component;

@Aspect
@Component
public class LoggingAspect {
    @Around("execution(* com.shop.OrderService.*(..))")
    public Object skips(ProceedingJoinPoint joinPoint) {
        return null;
    }

    @Around("execution(* com.shop.OrderService.*(..))")
    public Object drops(ProceedingJoinPoint joinPoint) throws Throwable {
        joinPoint.proceed();
        return "done";
    }

    @Around("execution(* com.shop.OrderService.*(..))")
    public Object keeps(ProceedingJoinPoint joinPoint) throws Throwable {
        Object result = joinPoint.proceed();
        return result;
    }

    @Around("execution(* com.shop.OrderService.*(..))")
    public void quiet(ProceedingJoinPoint joinPoint) throws Throwable {
        joinPoint.proceed();
    }
}
