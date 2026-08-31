package com.acme.jobs;

import jakarta.persistence.*;
import static org.junit.Assert.assertTrue;

/** A job. */
@Entity
@Table(name = "jobs")
public class Job extends BaseEntity implements Serializable {
    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "title", nullable = false, length = 120)
    private String title; // the title

    @ManyToOne(fetch = FetchType.LAZY)
    @JoinColumn(name = "company_id")
    private Company company;

    @OneToMany(mappedBy = "job")
    private Set<JobApplication> applications = new HashSet<>();
}
