package com.thehub.dao;

import com.thehub.db.DataAccessException;
import com.thehub.db.Database;
import com.thehub.model.Member;

import java.sql.Connection;
import java.sql.Date;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Types;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

/**
 * Create, read, update and delete for hub.member.
 *
 * <p>Every statement is a PreparedStatement with ? parameters: values are
 * never pasted into SQL text. Connections, statements and result sets are
 * closed by try-with-resources, even when an exception is thrown.
 */
public class MemberDao {

    private static final String COLUMNS =
            "member_id, first_name, last_name, email, phone, company_id, joined_on, status";

    private final Database db;

    public MemberDao(Database db) {
        this.db = db;
    }

    /** Inserts the member and returns it with its new id. */
    public Member create(Member m) {
        String sql = "INSERT INTO member (first_name, last_name, email, phone, company_id, joined_on, status) "
                   + "VALUES (?, ?, ?, ?, ?, ?, ?) RETURNING member_id";
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(sql)) {
            bindFields(ps, m);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    throw new DataAccessException("Member insert returned no id");
                }
                return m.withId(rs.getInt("member_id"));
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not create member", e);
        }
    }

    public Optional<Member> findById(int memberId) {
        return findOne("SELECT " + COLUMNS + " FROM member WHERE member_id = ?", memberId);
    }

    /**
     * Email lookup ignores case, like the database's unique rule.
     *
     * <p>The {@code ::citext} cast is required, not decoration: the driver
     * sends the parameter as varchar, and {@code citext = varchar} resolves to
     * a case-sensitive text comparison. Without the cast, looking up
     * "LINDA@owusuco.com" finds nobody.
     */
    public Optional<Member> findByEmail(String email) {
        return findOne("SELECT " + COLUMNS + " FROM member WHERE email = ?::citext", email);
    }

    public List<Member> findAll() {
        String sql = "SELECT " + COLUMNS + " FROM member ORDER BY member_id";
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(sql);
             ResultSet rs = ps.executeQuery()) {
            List<Member> members = new ArrayList<>();
            while (rs.next()) {
                members.add(map(rs));
            }
            return members;
        } catch (SQLException e) {
            throw new DataAccessException("Could not list members", e);
        }
    }

    /** Saves every field of an existing member. Returns false if no such member. */
    public boolean update(Member m) {
        if (m.memberId() == null) {
            throw new IllegalArgumentException("Cannot update a member that has not been saved");
        }
        String sql = "UPDATE member SET first_name = ?, last_name = ?, email = ?, phone = ?, "
                   + "company_id = ?, joined_on = ?, status = ? WHERE member_id = ?";
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(sql)) {
            bindFields(ps, m);
            ps.setInt(8, m.memberId());
            return ps.executeUpdate() == 1;
        } catch (SQLException e) {
            throw new DataAccessException("Could not update member " + m.memberId(), e);
        }
    }

    /**
     * Deletes a member. The database refuses if they have memberships or
     * bookings (history is kept; set status LEFT instead): see
     * {@link DataAccessException#isStillReferenced()}.
     */
    public boolean delete(int memberId) {
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement("DELETE FROM member WHERE member_id = ?")) {
            ps.setInt(1, memberId);
            return ps.executeUpdate() == 1;
        } catch (SQLException e) {
            throw new DataAccessException("Could not delete member " + memberId, e);
        }
    }

    // --- helpers -------------------------------------------------------

    private Optional<Member> findOne(String sql, Object key) {
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setObject(1, key);
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? Optional.of(map(rs)) : Optional.empty();
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not read member", e);
        }
    }

    /** Binds parameters 1-7 in the order used by INSERT and UPDATE. */
    private static void bindFields(PreparedStatement ps, Member m) throws SQLException {
        ps.setString(1, m.firstName());
        ps.setString(2, m.lastName());                    // setString(null) stores NULL
        ps.setString(3, m.email());
        ps.setString(4, m.phone());
        ps.setObject(5, m.companyId(), Types.INTEGER);    // null-safe for an optional FK
        ps.setDate(6, Date.valueOf(m.joinedOn()));
        ps.setString(7, m.status());
    }

    private static Member map(ResultSet rs) throws SQLException {
        return new Member(
                rs.getInt("member_id"),
                rs.getString("first_name"),
                rs.getString("last_name"),
                rs.getString("email"),
                rs.getString("phone"),
                rs.getObject("company_id", Integer.class),
                rs.getDate("joined_on").toLocalDate(),
                rs.getString("status"));
    }
}
