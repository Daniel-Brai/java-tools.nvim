package com.shop;

import java.util.List;
import org.springframework.stereotype.Controller;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.servlet.ModelAndView;

@Controller
public class OwnerController {
    @GetMapping("/owners/{id}")
    public ModelAndView show(@PathVariable int id, List<Owner> all) {
        ModelAndView modelAndView = new ModelAndView("owners/details");
        Owner owner = new Owner();
        modelAndView.addObject(owner);
        modelAndView.addObject(all);
        return modelAndView;
    }
}
