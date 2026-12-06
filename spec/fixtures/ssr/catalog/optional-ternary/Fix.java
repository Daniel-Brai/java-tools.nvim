package com.acme.users;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

public class NicknameFix {

    private static final String DEFAULT_NAME = "anonymous";

    String literal(Optional<String> nickname) {
        return nickname.isPresent() ? nickname.get() : "anonymous";
    }

    String constant(Optional<String> nickname) {
        String shown = nickname.isPresent() ? nickname.get() : DEFAULT_NAME;
        return shown;
    }

    String field(Settings settings) {
        return settings.nickname.isPresent() ? settings.nickname.get() : "none";
    }

    Path lazyCall(Optional<Path> home) {
        return home.isPresent() ? home.get() : defaultHome();
    }

    List<String> lazyNew(Optional<List<String>> tags) {
        List<String> shown = tags.isPresent() ? tags.get() : new ArrayList<>();
        return shown;
    }

    String lazyConcat(Optional<String> nickname, String suffix) {
        return nickname.isPresent() ? nickname.get() : DEFAULT_NAME + suffix;
    }

    void consumer(Optional<User> user) {
        if (user.isPresent()) {
            notify(user.get());
        }
    }

    void methodOnValue(Optional<User> user, Clock clock) {
        if (user.isPresent()) {
            user.get().touch(clock);
        }
    }

    void consumerWithoutBraces(Optional<User> user) {
        if (user.isPresent()) notify(user.get());
    }

    void methodOnValueWithoutBraces(Optional<User> user, Clock clock) {
        if (user.isPresent()) user.get().touch(clock);
    }
}
