interface UserRepository extends JpaRepository<User, Long> {
    @Query("select u from User u " +
           "where u.email = :email")
    Optional<User> byEmail(String email);

    @Query(value = """
        select *
        from users
        """, nativeQuery = true)
    List<User> all();
}
