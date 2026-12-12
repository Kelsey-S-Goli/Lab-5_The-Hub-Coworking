package com.thehub.db;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.logging.Logger;

/**
 * Where to connect, resolved once from settings. Kept apart from
 * {@link Database} so it can be built and tested without a live database.
 *
 * <p>Settings use the same names as the project's {@code .env} file, so the
 * Java code and docker-compose always agree:
 * {@code POSTGRES_HOST} (default localhost), {@code POSTGRES_PORT} (default 5433),
 * {@code POSTGRES_DB}, {@code POSTGRES_USER}, {@code POSTGRES_PASSWORD}.
 * {@code HUB_DB_URL} overrides the whole JDBC URL.
 *
 * <p>Security note: the password is held as a {@code String} for the life of
 * the object, which is acceptable for this lab. A production version would
 * fetch it from a secret manager and keep it out of long-lived objects.
 *
 * @param source where the settings came from, for diagnostics; never the values
 */
public record DbConfig(String url, String user, String password, String source) {

    private static final Logger LOG = Logger.getLogger(DbConfig.class.getName());

    private static final List<String> KEYS = List.of(
            "HUB_DB_URL", "POSTGRES_HOST", "POSTGRES_PORT", "POSTGRES_DB", "POSTGRES_USER", "POSTGRES_PASSWORD");

    /** Do not print the password. */
    @Override
    public String toString() {
        return "DbConfig[url=" + url + ", user=" + user + ", source=" + source + "]";
    }

    /**
     * Reads {@code .env} from the current folder or its parent (the project
     * root when run from java/), then lets environment variables override it.
     * Logs which source was used, so a wrong working directory is noticed.
     */
    public static DbConfig fromEnvironment() {
        Map<String, String> settings = new HashMap<>();
        String source = "environment variables only (no .env found in . or ..)";
        for (Path candidate : List.of(Path.of(".env"), Path.of("..", ".env"))) {
            if (Files.isRegularFile(candidate)) {
                settings.putAll(parseEnvFile(candidate));
                source = candidate.toAbsolutePath().normalize() + " (environment variables override it)";
                break;
            }
        }
        for (String key : KEYS) {
            String value = System.getenv(key);
            if (value != null && !value.isBlank()) {
                settings.put(key, value);
            }
        }
        LOG.info("Database settings from " + source);
        return fromSettings(settings, source);
    }

    /** Builds the config from already-collected settings (no I/O: unit-testable). */
    public static DbConfig fromSettings(Map<String, String> settings, String source) {
        String password = settings.get("POSTGRES_PASSWORD");
        if (password == null || password.isBlank()) {
            throw new IllegalStateException("POSTGRES_PASSWORD is not set (" + source + ")");
        }
        String url = settings.get("HUB_DB_URL");
        if (url == null || url.isBlank()) {
            url = "jdbc:postgresql://" + settings.getOrDefault("POSTGRES_HOST", "localhost")
                    + ":" + settings.getOrDefault("POSTGRES_PORT", "5433")
                    + "/" + settings.getOrDefault("POSTGRES_DB", "hub_coworking");
        }
        // Tables live in schema hub; extensions (citext) in public.
        url += (url.contains("?") ? "&" : "?") + "currentSchema=hub,public";
        return new DbConfig(url, settings.getOrDefault("POSTGRES_USER", "postgres"), password, source);
    }

    /** KEY=VALUE lines; blank lines and # comments are skipped. */
    static Map<String, String> parseEnvFile(Path file) {
        Map<String, String> values = new HashMap<>();
        try {
            for (String line : Files.readAllLines(file)) {
                String trimmed = line.strip();
                int eq = trimmed.indexOf('=');
                if (trimmed.isEmpty() || trimmed.startsWith("#") || eq < 1) {
                    continue;
                }
                values.put(trimmed.substring(0, eq).strip(), trimmed.substring(eq + 1).strip());
            }
        } catch (IOException e) {
            throw new IllegalStateException("Could not read " + file, e);
        }
        return values;
    }
}
