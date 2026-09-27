package com.shop;

import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.springframework.stereotype.Component;

@Aspect
@Component
public class LoggingAspect {
    @Around("Pointcuts.orders() && @annotation(audited)")
    public Object bound(ProceedingJoinPoint joinPoint, Audited audited) throws Throwable {
        return joinPoint.proceed();
    }

    @Around("Pointcuts.orders() && !@annotation(com.shop.Audited) && execution(public void *(..))")
    public Object unbound(ProceedingJoinPoint joinPoint) throws Throwable {
        return joinPoint.proceed();
    }
}
