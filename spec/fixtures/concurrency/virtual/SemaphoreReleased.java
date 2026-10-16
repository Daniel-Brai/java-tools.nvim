package com.example.jobs;

import java.util.concurrent.Semaphore;

class ConnectionGate {

    final Semaphore gate = new Semaphore(3);

    void enter() throws Exception {
        gate.acquire();
        try {
            System.out.println("inside");
        } finally {
            gate.release();
        }
    }
}
