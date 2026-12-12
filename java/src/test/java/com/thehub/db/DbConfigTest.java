package com.thehub.db;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;

/** Unit tests: no database needed. */
class DbConfigTest {

    @Test
    void buildsUrlFromSettingsWithDefaults() {
        DbConfig config = DbConfig.fromSettings(Map.of("POSTGRES_PASSWORD", "pw"), "test");

        assertEquals("jdbc:postgresql://localhost:5433/hub_coworking?currentSchema=hub,public", config.url());
        assertEquals("postgres", config.user());
    }

    @Test
    void portAndDatabaseComeFromTheSameSettingsAsDockerCompose() {
        DbConfig config = DbConfig.fromSettings(
                Map.of("POSTGRES_PASSWORD", "pw", "POSTGRES_PORT", "6000", "POSTGRES_DB", "other"), "test");

        assertEquals("jdbc:postgresql://localhost:6000/other?currentSchema=hub,public", config.url());
    }

    @Test
    void explicitUrlWins() {
        DbConfig config = DbConfig.fromSettings(
                Map.of("POSTGRES_PASSWORD", "pw", "HUB_DB_URL", "jdbc:postgresql://db:5432/x?ssl=true"), "test");

        assertEquals("jdbc:postgresql://db:5432/x?ssl=true&currentSchema=hub,public", config.url());
    }

    @Test
    void missingPasswordFailsLoudly() {
        assertThrows(IllegalStateException.class, () -> DbConfig.fromSettings(Map.of(), "test"));
    }

    @Test
    void toStringNeverShowsThePassword() {
        DbConfig config = DbConfig.fromSettings(Map.of("POSTGRES_PASSWORD", "s3cret"), "test");

        assertFalse(config.toString().contains("s3cret"));
    }

    @Test
    void envFileSkipsCommentsAndBlankLines(@TempDir Path dir) throws IOException {
        Path env = dir.resolve(".env");
        Files.writeString(env, "# comment\n\nPOSTGRES_DB = hub\nPOSTGRES_PASSWORD=a=b\nnot a setting\n");

        Map<String, String> values = DbConfig.parseEnvFile(env);

        assertEquals(Map.of("POSTGRES_DB", "hub", "POSTGRES_PASSWORD", "a=b"), values);
    }
}
