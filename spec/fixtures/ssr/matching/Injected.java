class UserDirectory {

    @Autowired
    private UserService users;

    @Autowired
    Repo<Job, Long> repo;

    @Autowired
    void set(Clock clock) {
    }
}
