package com.thehub.db;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.HashMap;
import java.util.Map;

/**
 * Opens connections to the Hub database.
 *
 * <p>Settings come from environment variables, falling back to the project's
 * {@code .env} file (the same one docker-compose uses):
 * <ul>
 *   <li>{@code HUB_DB_URL}, default {@code jdbc:postgresql://localhost:5433/<POSTGRES_DB>}</li>
 *   <li>{@code POSTGRES_USER}, {@code POSTGRES_PASSWORD}, {@code POSTGRES_DB}</li>
 * </ul>
 *
 * <p>Every connection says which staff member it acts for, because the
 * database refuses audited changes without one ({@code hub.staff_id}).
 */
public final class Database {

    private final String url;
    private final String user;
    private final String password;
    private final int staffId;

    private Database(String url, String user, String password, int staffId) {
        this.url = url;
        this.user = user;
        this.password = password;
        this.staffId = staffId;
    }

    /** Connects as the staff member with this email (looked up in hub.staff). */
    public static Database forStaff(String staffEmail) {
        Map<String, String> env = loadSettings();
        String db = env.getOrDefault("POSTGRES_DB", "hub_coworking");
        String url = env.getOrDefault("HUB_DB_URL", "jdbc:postgresql://localhost:5433/" + db)
                + "?currentSchema=hub,public";
        String user = env.getOrDefault("POSTGRES_USER", "postgres");
        String password = env.get("POSTGRES_PASSWORD");
        if (password == null) {
            throw new IllegalStateException("POSTGRES_PASSWORD is not set (environment or .env file)");
        }
        return new Database(url, user, password, lookUpStaffId(url, user, password, staffEmail));
    }

    /**
     * Opens a new connection tagged with this staff member.
     * The caller closes it, normally with try-with-resources.
     */
    public Connection connect() throws SQLException {
        Connection conn = DriverManager.getConnection(url, user, password);
        try (PreparedStatement ps = conn.prepareStatement("SELECT set_config('hub.staff_id', ?, false)")) {
            ps.setString(1, Integer.toString(staffId));
            ps.execute();
        } catch (SQLException e) {
            conn.close();          // do not leak the connection if tagging fails
            throw e;
        }
        return conn;
    }

    public int staffId() {
        return staffId;
    }

    private static int lookUpStaffId(String url, String user, String password, String email) {
        String sql = "SELECT staff_id FROM staff WHERE email = ?::citext AND is_active";
        try (Connection conn = DriverManager.getConnection(url, user, password);
             PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setString(1, email);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    throw new IllegalArgumentException("No active staff member with email " + email);
                }
                return rs.getInt(1);
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not look up staff member " + email, e);
        }
    }

    /** Environment variables win; otherwise read KEY=VALUE lines from .env. */
    private static Map<String, String> loadSettings() {
        Map<String, String> settings = new HashMap<>();
        for (Path candidate : new Path[] {Path.of(".env"), Path.of("..", ".env")}) {
            if (Files.isRegularFile(candidate)) {
                try {
                    for (String line : Files.readAllLines(candidate)) {
                        String trimmed = line.strip();
                        int eq = trimmed.indexOf('=');
                        if (trimmed.isEmpty() || trimmed.startsWith("#") || eq < 1) {
                            continue;
                        }
                        settings.put(trimmed.substring(0, eq).strip(), trimmed.substring(eq + 1).strip());
                    }
                } catch (IOException e) {
                    throw new IllegalStateException("Could not read " + candidate, e);
                }
                break;
            }
        }
        for (String key : new String[] {"HUB_DB_URL", "POSTGRES_USER", "POSTGRES_PASSWORD", "POSTGRES_DB"}) {
            String value = System.getenv(key);
            if (value != null && !value.isBlank()) {
                settings.put(key, value);
            }
        }
        return settings;
    }
}
