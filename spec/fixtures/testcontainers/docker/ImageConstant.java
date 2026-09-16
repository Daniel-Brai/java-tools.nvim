package com.shop;

import org.testcontainers.containers.GenericContainer;

class ImageConstant {
    GenericContainer<?> app = new GenericContainer<>(IMAGE);
}
