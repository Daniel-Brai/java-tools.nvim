public record JobDto(Long id, @NotNull String title, List<String> tags) {

    public static <T> T pick(T first, T second) {
        return first;
    }

    enum Kind {
        FULL_TIME("ft"),
        PART_TIME("pt") {
        };

        Kind(String code) {
        }
    }
}
