package com.shop;

import org.aspectj.lang.JoinPoint;
import org.aspectj.lang.annotation.AfterReturning;
import org.aspectj.lang.annotation.AfterThrowing;
import org.aspectj.lang.annotation.Aspect;
import org.springframework.stereotype.Component;

@Aspect
@Component
public class LoggingAspect {
    @AfterReturning(pointcut = "execution(* *(..))", returning = "result")
    public void logReturn(JoinPoint joinPoint) {
    }

    @AfterThrowing(pointcut = "execution(* *(..))", throwing = "ex")
    public void logFailure() {
    }

    @AfterReturning(pointcut = "execution(* *(..))", returning = "result")
    public void logResult(Object result) {
    }
}
