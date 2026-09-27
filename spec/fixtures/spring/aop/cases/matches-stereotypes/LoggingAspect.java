package com.shop;

import org.aspectj.lang.annotation.Aspect;
import org.aspectj.lang.annotation.Before;
import org.aspectj.lang.annotation.Pointcut;
import org.springframework.stereotype.Component;

@Aspect
@Component
public class LoggingAspect {
    @Pointcut("within(@org.springframework.stereotype.Service *)"
            + " || within(@org.springframework.stereotype.Repository *)")
    public void stereotypes() {
    }

    @Before("stereotypes() && execution(* *.cancel(..))")
    public void onCancel() {
    }
}
