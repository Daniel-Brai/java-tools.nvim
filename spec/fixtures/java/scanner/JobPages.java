@Controller
class JobPages {
    @GetMapping({"/jobs", "/all"})
    String list(Model model) {
        model.addAttribute("jobs", repo.findAll());
        if (missing) {
            return "redirect:/";
        }
        return "jobs/list";
    }
}
