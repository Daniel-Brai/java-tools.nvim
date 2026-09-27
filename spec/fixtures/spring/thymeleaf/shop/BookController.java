package com.shop;

import java.util.HashMap;
import java.util.Map;
import lombok.RequiredArgsConstructor;
import org.springframework.data.domain.PageRequest;
import org.springframework.stereotype.Controller;
import org.springframework.ui.Model;
import org.springframework.web.bind.annotation.GetMapping;

@Controller
@RequiredArgsConstructor
public class BookController {
    private final BookRepository books;

    private final Catalog catalog;

    @GetMapping("/books")
    public String list(Model model) {
        var mine = books.findByTitleContaining("x");
        Map<String, Book> byTitle = new HashMap<>();
        model.addAttribute("all", books.findAll());
        model.addAttribute("paged", books.findAll(PageRequest.of(0, 10)));
        model.addAttribute("one", books.findById(1L).orElseThrow());
        model.addAttribute("views", catalog.page(0));
        model.addAttribute("mine", mine);
        model.addAttribute("byTitle", byTitle);
        model.addAttribute("mystery", somewhere());
        return "books/list";
    }
}
