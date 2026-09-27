package com.shop;

import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.aspectj.lang.annotation.Pointcut;
import org.springframework.stereotype.Component;

@Aspect
@Component
public class LoggingAspect {
    @Pointcut("execution(* com.shop.OrderService.*(..))")
    public void all() {
    }

    @Before("execution(public * *(String, int))")
    public void byParams() {
    }

    @Before("within(com.shop.OrderService) && args(Long)")
    public void byArgs() {
    }

    @Before("bean(orderService) && !execution(* *.ship(..))")
    public void byBean() {
    }

    @Before("execution(* *..Pricing+.price(..))")
    public void bySubtype() {
    }

    @Before("execution(* com.shop..*.assist())")
    public void notABean() {
    }
}
