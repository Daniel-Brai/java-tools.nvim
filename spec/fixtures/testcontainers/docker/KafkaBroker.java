package com.shop;

import org.testcontainers.kafka.KafkaContainer;
import org.testcontainers.utility.DockerImageName;

class KafkaBroker {
    KafkaContainer broker = new KafkaContainer(DockerImageName.parse("apache/kafka:3.8.0"));
}
