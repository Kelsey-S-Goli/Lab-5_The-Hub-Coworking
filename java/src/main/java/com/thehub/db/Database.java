package com.thehub.db;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;

/**
 * Opens connections to the Hub database on behalf of one staff member.
 *
 * <p>Every connection says which staff member it acts for, because the
 * database refuses audited changes without one ({@code hub.staff_id}).
 * Where to connect comes from a {@link DbConfig}.
 */
public final class Database {

    private final DbConfig config;
    private final int staffId;

    public Database(DbConfig config, int staffId) {
        this.config = config;
        this.staffId = staffId;
    }

    /** Looks up the active staff member with this email and acts as them. */
    public static Database forStaff(DbConfig config, String staffEmail) {
        // email is citext in the schema; the cast makes the comparison ignore case.
        String sql = "SELECT staff_id FROM staff WHERE email = ?::citext AND is_active";
        try (Connection conn = DriverManager.getConnection(config.url(), config.user(), config.password());
             PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setString(1, staffEmail);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    // The email is not echoed: error messages may end up in logs.
                    throw new IllegalArgumentException(
                            "No active staff member matches the configured staff email "
                            + "(has 03_seed.sql been run?)");
                }
                return new Database(config, rs.getInt(1));
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not look up the staff member", e);
        }
    }

    /**
     * Opens a new connection tagged with this staff member.
     * The caller closes it, normally with try-with-resources.
     */
    public Connection connect() throws SQLException {
        Connection conn = DriverManager.getConnection(config.url(), config.user(), config.password());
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

    public DbConfig config() {
        return config;
    }
}
