package com.acme.users;

import java.io.IOException;
import java.util.Optional;

public class NicknameKeep {

    private final Mailer mail;

    public NicknameKeep(Mailer mail) {
        this.mail = mail;
    }

    String otherOptional(Optional<String> nickname, Optional<String> other) {
        return nickname.isPresent() ? other.get() : "anonymous";
    }

    String negated(Optional<String> nickname) {
        return !nickname.isPresent() ? nickname.get() : "anonymous";
    }

    String partOfCondition(Optional<String> nickname, boolean admin) {
        return admin && nickname.isPresent() ? nickname.get() : "anonymous";
    }

    boolean partOfLargerExpression(Optional<Boolean> flag, boolean fallback, boolean enabled) {
        return flag.isPresent() ? flag.get() : fallback && enabled;
    }

    String callOnTheOptional(Repo repo, long id) {
        return repo.find(id).isPresent() ? repo.find(id).get() : "anonymous";
    }

    String changedLocal(Optional<String> nickname) {
        String fallback = load();
        fallback = fallback.trim();
        return nickname.isPresent() ? nickname.get() : fallback.concat("!");
    }

    void hasElse(Optional<User> user) {
        if (user.isPresent()) {
            notify(user.get());
        } else {
            log("no user");
        }
    }

    void twoStatements(Optional<User> user) {
        if (user.isPresent()) {
            notify(user.get());
            audit();
        }
    }

    void readsTwice(Optional<User> user) {
        if (user.isPresent()) {
            user.get().rename(user.get().name());
        }
    }

    void mayThrow(Optional<User> user) throws IOException {
        if (user.isPresent()) {
            mail.send(user.get());
        }
    }

    void nameTaken(Optional<User> user, String value) {
        if (user.isPresent()) {
            notify(user.get());
        }
    }

    void changedCapture(Optional<User> user) {
        String prefix = "a";
        prefix = prefix + "b";
        if (user.isPresent()) {
            user.get().rename(prefix);
        }
    }

    void hasElseWithoutBraces(Optional<User> user) {
        if (user.isPresent()) notify(user.get());
        else log("no user");
    }

    void mayThrowWithoutBraces(Optional<User> user) throws IOException {
        if (user.isPresent()) mail.send(user.get());
    }

    void readsTwiceWithoutBraces(Optional<User> user) {
        if (user.isPresent()) user.get().rename(user.get().name());
    }
}
