package com.shop;

import com.other.Lonely;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Import;

@Configuration
@Import(Lonely.class)
public class Config {
    @Bean
    public Mailer mailer() {
        return new Mailer();
    }
}
