package com.thehub.dao;

import com.thehub.db.DataAccessException;
import com.thehub.db.Database;
import com.thehub.model.Booking;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

/**
 * Create, read, update and delete for hub.booking.
 *
 * <p>The business rules live in the database, not here: a double booking,
 * a booking that is not whole hours, or one without an active membership is
 * refused by PostgreSQL and arrives as a {@link DataAccessException} (see
 * {@link DataAccessException#isDoubleBooking()}). Every change is written to
 * the audit log under the staff member the {@link Database} acts for.
 */
public class BookingDao {

    private static final String COLUMNS = "booking_id, member_id, resource_id, start_at, end_at, status";

    private final Database db;

    public BookingDao(Database db) {
        this.db = db;
    }

    /** Inserts the booking and returns it with its new id. */
    public Booking create(Booking b) {
        String sql = "INSERT INTO booking (member_id, resource_id, start_at, end_at, status) "
                   + "VALUES (?, ?, ?, ?, ?) RETURNING booking_id";
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(sql)) {
            bindFields(ps, b);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    throw new DataAccessException("Booking insert returned no id");
                }
                return b.withId(rs.getInt("booking_id"));
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not create booking", e);
        }
    }

    public Optional<Booking> findById(int bookingId) {
        String sql = "SELECT " + COLUMNS + " FROM booking WHERE booking_id = ?";
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, bookingId);
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? Optional.of(map(rs)) : Optional.empty();
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not read booking " + bookingId, e);
        }
    }

    /**
     * A member's bookings that overlap the window [from, to), oldest first.
     * A booking counts if any part of it falls inside the window, so one that
     * starts before {@code from} but runs into it is included.
     */
    public List<Booking> findByMemberOverlapping(int memberId, OffsetDateTime from, OffsetDateTime to) {
        String sql = "SELECT " + COLUMNS + " FROM booking "
                   + "WHERE member_id = ? AND start_at < ? AND end_at > ? ORDER BY start_at";
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setInt(1, memberId);
            ps.setObject(2, to);
            ps.setObject(3, from);
            try (ResultSet rs = ps.executeQuery()) {
                List<Booking> bookings = new ArrayList<>();
                while (rs.next()) {
                    bookings.add(map(rs));
                }
                return bookings;
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not list bookings of member " + memberId, e);
        }
    }

    /** Saves every field of an existing booking. Returns false if no such booking. */
    public boolean update(Booking b) {
        if (b.bookingId() == null) {
            throw new IllegalArgumentException("Cannot update a booking that has not been saved");
        }
        String sql = "UPDATE booking SET member_id = ?, resource_id = ?, start_at = ?, end_at = ?, status = ? "
                   + "WHERE booking_id = ?";
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(sql)) {
            bindFields(ps, b);
            ps.setInt(6, b.bookingId());
            return ps.executeUpdate() == 1;
        } catch (SQLException e) {
            throw new DataAccessException("Could not update booking " + b.bookingId(), e);
        }
    }

    /**
     * Cancels a booking: the row is kept for disputes and the slot is freed.
     * This is how the business normally removes a booking.
     */
    public boolean cancel(int bookingId) {
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(
                     "UPDATE booking SET status = 'CANCELLED' WHERE booking_id = ? AND status <> 'CANCELLED'")) {
            ps.setInt(1, bookingId);
            return ps.executeUpdate() == 1;
        } catch (SQLException e) {
            throw new DataAccessException("Could not cancel booking " + bookingId, e);
        }
    }

    /** Deletes the row outright (e.g. one made in error). The audit log keeps a copy. */
    public boolean delete(int bookingId) {
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement("DELETE FROM booking WHERE booking_id = ?")) {
            ps.setInt(1, bookingId);
            return ps.executeUpdate() == 1;
        } catch (SQLException e) {
            throw new DataAccessException("Could not delete booking " + bookingId, e);
        }
    }

    // --- helpers -------------------------------------------------------

    /** Binds parameters 1-5 in the order used by INSERT and UPDATE. */
    private static void bindFields(PreparedStatement ps, Booking b) throws SQLException {
        ps.setInt(1, b.memberId());
        ps.setInt(2, b.resourceId());
        ps.setObject(3, b.startAt());          // OffsetDateTime -> timestamptz
        ps.setObject(4, b.endAt());
        ps.setString(5, b.status());
    }

    private static Booking map(ResultSet rs) throws SQLException {
        return new Booking(
                rs.getInt("booking_id"),
                rs.getInt("member_id"),
                rs.getInt("resource_id"),
                rs.getObject("start_at", OffsetDateTime.class),
                rs.getObject("end_at", OffsetDateTime.class),
                rs.getString("status"));
    }
}
