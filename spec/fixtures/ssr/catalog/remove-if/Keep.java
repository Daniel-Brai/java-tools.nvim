package com.acme.jobs;

import java.io.IOException;
import java.util.Iterator;
import java.util.List;

public class ExpiredKeep {

    private final Cleaner cleaner;

    public ExpiredKeep(Cleaner cleaner) {
        this.cleaner = cleaner;
    }

    void readsTwice(List<Job> jobs) {
        for (Iterator<Job> it = jobs.iterator(); it.hasNext();) {
            if (it.next().expired() && it.next().stale()) {
                it.remove();
            }
        }
    }

    void doesMoreThanRemove(List<Job> jobs) {
        for (Iterator<Job> it = jobs.iterator(); it.hasNext();) {
            Job job = it.next();
            if (job.expired()) {
                cleaner.clean(job);
                it.remove();
            }
        }
    }

    void iteratorUsedAfterwards(List<Job> jobs) {
        Iterator<Job> it = jobs.iterator();
        while (it.hasNext()) {
            if (it.next().expired()) {
                it.remove();
            }
        }
        System.out.println(it.hasNext());
    }

    void checkedException(List<Job> jobs) throws IOException {
        for (Iterator<Job> it = jobs.iterator(); it.hasNext();) {
            if (cleaner.dirty(it.next())) {
                it.remove();
            }
        }
    }

    void changedCapture(List<Job> jobs) {
        int limit = 3;
        limit = limit * 2;
        for (Iterator<Job> it = jobs.iterator(); it.hasNext();) {
            if (it.next().age() > limit) {
                it.remove();
            }
        }
    }

    void supertypeVariable(List<String> names) {
        for (Iterator<String> it = names.iterator(); it.hasNext();) {
            Object name = it.next();
            if (cleaner.known(name)) {
                it.remove();
            }
        }
    }

    void nameTaken(List<Job> jobs, Job item) {
        for (Iterator<Job> it = jobs.iterator(); it.hasNext();) {
            if (it.next().sameAs(item)) {
                it.remove();
            }
        }
    }

    void checksHasNext(List<Job> jobs) {
        for (Iterator<Job> it = jobs.iterator(); it.hasNext();) {
            if (it.next().expired() || !it.hasNext()) {
                it.remove();
            }
        }
    }
}
