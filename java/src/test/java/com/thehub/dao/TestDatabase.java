package com.thehub.dao;

import com.thehub.db.Database;
import com.thehub.db.DbConfig;

import static org.junit.jupiter.api.Assumptions.assumeTrue;

/**
 * Connects the integration tests to the docker-compose database, or skips
 * them (rather than failing) when it is not running or not seeded.
 */
final class TestDatabase {

    static final String STAFF_EMAIL = "manager@thehub.example";

    static Database connectOrSkip() {
        try {
            return Database.forStaff(DbConfig.fromEnvironment(), STAFF_EMAIL);
        } catch (RuntimeException e) {
            assumeTrue(false, "Database not available, skipping: " + e.getMessage());
            return null;   // not reached
        }
    }

    private TestDatabase() {
    }
}
