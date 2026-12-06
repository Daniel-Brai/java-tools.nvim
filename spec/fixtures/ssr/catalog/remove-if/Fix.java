package com.acme.jobs;

import java.util.Iterator;
import java.util.List;
import java.util.Map;

public class ExpiredFix {

    void inCondition(List<Job> jobs) {
        for (Iterator<Job> it = jobs.iterator(); it.hasNext();) {
            if (it.next().expired()) {
                it.remove();
            }
        }
    }

    void asArgument(List<Job> jobs, Cleaner cleaner) {
        for (Iterator<Job> it = jobs.iterator(); it.hasNext();) {
            if (cleaner.dirty(it.next())) it.remove();
        }
    }

    void inVariable(List<Job> jobs) {
        for (Iterator<Job> it = jobs.iterator(); it.hasNext();) {
            Job job = it.next();
            if (job.expired() && job.age() > 3) {
                it.remove();
            }
        }
    }

    void whileLoop(List<Job> jobs) {
        Iterator<Job> it = jobs.iterator();
        while (it.hasNext()) {
            if (!it.next().running()) {
                it.remove();
            }
        }
    }

    void fromAMap(Map<String, Job> byName) {
        for (Iterator<Job> it = byName.values().iterator(); it.hasNext();) {
            final Job job = it.next();
            if (job.expired()) it.remove();
        }
    }
}
