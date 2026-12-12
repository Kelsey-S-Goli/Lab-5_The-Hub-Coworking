package com.thehub.dao;

import com.thehub.db.DataAccessException;
import com.thehub.db.Database;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.Optional;

/** Read-only lookups on hub.resource (rooms and desks). */
public class ResourceDao {

    private final Database db;

    public ResourceDao(Database db) {
        this.db = db;
    }

    /** The id of the room or desk with this exact name, e.g. "Room A". */
    public Optional<Integer> findIdByName(String name) {
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement("SELECT resource_id FROM resource WHERE name = ?")) {
            ps.setString(1, name);
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? Optional.of(rs.getInt(1)) : Optional.empty();
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not look up resource " + name, e);
        }
    }
}
