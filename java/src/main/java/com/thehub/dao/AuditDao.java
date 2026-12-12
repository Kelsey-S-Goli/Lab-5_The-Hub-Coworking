package com.thehub.dao;

import com.thehub.db.DataAccessException;
import com.thehub.db.Database;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.List;

/** Read-only access to hub.audit_log: who changed a row, when, and what. */
public class AuditDao {

    /** One change to one row, oldest first in {@link #historyOf}. */
    public record AuditEntry(OffsetDateTime changedAt, String changedBy, String action, String changes) {
    }

    private final Database db;

    public AuditDao(Database db) {
        this.db = db;
    }

    /**
     * The change history of one row, e.g. {@code historyOf("booking", 59)}.
     * For updates, {@code changes} lists only the fields that changed,
     * as "field: old -> new".
     */
    public List<AuditEntry> historyOf(String tableName, int rowPk) {
        String sql = """
                SELECT a.changed_at, s.full_name, a.action,
                       CASE a.action
                           WHEN 'INSERT' THEN 'created'
                           WHEN 'DELETE' THEN 'deleted'
                           ELSE (SELECT string_agg(k || ': ' || (a.old_values ->> k) || ' -> ' || (a.new_values ->> k),
                                                   ', ' ORDER BY k)
                                 FROM   jsonb_object_keys(a.new_values) AS k
                                 WHERE  a.old_values -> k IS DISTINCT FROM a.new_values -> k)
                       END AS changes
                FROM   audit_log a
                JOIN   staff s ON s.staff_id = a.changed_by_staff_id
                WHERE  a.table_name = ? AND a.row_pk = ?
                ORDER  BY a.audit_id
                """;
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setString(1, tableName);
            ps.setString(2, Integer.toString(rowPk));
            try (ResultSet rs = ps.executeQuery()) {
                List<AuditEntry> entries = new ArrayList<>();
                while (rs.next()) {
                    entries.add(new AuditEntry(
                            rs.getObject("changed_at", OffsetDateTime.class),
                            rs.getString("full_name"),
                            rs.getString("action"),
                            rs.getString("changes")));
                }
                return entries;
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not read the audit history of " + tableName + " " + rowPk, e);
        }
    }
}
