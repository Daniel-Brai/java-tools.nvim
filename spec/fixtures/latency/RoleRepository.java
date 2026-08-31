interface RoleRepository {
    @Query("select r from Role r")
    java.util.List<Role> all();
}
