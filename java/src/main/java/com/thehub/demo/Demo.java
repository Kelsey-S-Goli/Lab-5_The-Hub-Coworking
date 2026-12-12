package com.thehub.demo;

import com.thehub.dao.BookingDao;
import com.thehub.dao.MemberDao;
import com.thehub.db.DataAccessException;
import com.thehub.db.Database;
import com.thehub.model.Booking;
import com.thehub.model.Member;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;

/**
 * Exercises the data-access layer from plain Java: full CRUD on members and
 * bookings, plus the rules the database enforces (case-insensitive unique
 * email, no double booking, history kept). Safe to run repeatedly: it cleans
 * up what it creates.
 *
 * <p>Run from the java/ folder: {@code mvn -q compile exec:java}
 */
public final class Demo {

    private static final String STAFF_EMAIL = "manager@thehub.example";
    private static final String DEMO_EMAIL = "ama.mensah@example.com";
    /** Accra is UTC+0 all year. */
    private static final ZoneOffset ACCRA = ZoneOffset.UTC;

    public static void main(String[] args) {
        Database db = Database.forStaff(STAFF_EMAIL);
        System.out.println("Connected as staff member " + db.staffId() + " (" + STAFF_EMAIL + ")");

        memberCrud(new MemberDao(db));
        bookingCrud(db, new MemberDao(db), new BookingDao(db));

        System.out.println("\nDemo finished.");
    }

    // ------------------------------------------------------------------
    private static void memberCrud(MemberDao members) {
        heading("MEMBER: create, read, update, delete");

        // Leftover from an interrupted earlier run? Remove it first.
        members.findByEmail(DEMO_EMAIL).ifPresent(old -> members.delete(old.memberId()));

        Member ama = members.create(Member.newMember("Ama", "Mensah", DEMO_EMAIL, LocalDate.of(2025, 3, 1)));
        System.out.println("CREATE  " + ama);

        System.out.println("READ    by id:    " + members.findById(ama.memberId()).orElseThrow());
        System.out.println("READ    by email (any case): "
                + members.findByEmail("AMA.Mensah@Example.com").map(Member::fullName).orElse("not found"));
        System.out.println("READ    all:      " + members.findAll().size() + " members");

        boolean updated = members.update(ama.withPhone("+233 20 000 0000").withStatus("SUSPENDED"));
        System.out.println("UPDATE  phone and status -> " + updated + ": "
                + members.findById(ama.memberId()).orElseThrow());

        try {
            members.create(Member.newMember("Ama", "Duplicate", "AMA.MENSAH@example.com", LocalDate.now()));
            System.out.println("RULE    duplicate email accepted (unexpected!)");
        } catch (DataAccessException e) {
            System.out.println("RULE    same email in capitals refused (duplicate=" + e.isDuplicate() + ")");
        }

        try {
            Member nii = members.findByEmail("nii@armahdigital.com").orElseThrow();
            members.delete(nii.memberId());
            System.out.println("RULE    member with history deleted (unexpected!)");
        } catch (DataAccessException e) {
            System.out.println("RULE    deleting Nii Armah refused: he has bookings and invoices "
                    + "(still referenced=" + e.isStillReferenced() + ")");
        }

        System.out.println("DELETE  " + ama.fullName() + " -> " + members.delete(ama.memberId())
                + "; still there? " + members.findById(ama.memberId()).isPresent());
    }

    // ------------------------------------------------------------------
    private static void bookingCrud(Database db, MemberDao members, BookingDao bookings) {
        heading("BOOKING: create, read, update, cancel, delete");

        int naa = members.findByEmail("naa.dedei@example.com").orElseThrow().memberId();
        int kojo = members.findByEmail("kojo.anane@example.com").orElseThrow().memberId();
        int roomA = resourceId(db, "Room A");
        OffsetDateTime day = OffsetDateTime.of(2025, 3, 3, 0, 0, 0, 0, ACCRA);   // a Monday

        // Leftovers from an interrupted earlier run on the demo day? Remove them.
        for (int memberId : new int[] {naa, kojo}) {
            bookings.findByMember(memberId, day, day.plusDays(1)).forEach(b -> bookings.delete(b.bookingId()));
        }

        Booking b = bookings.create(Booking.newBooking(naa, roomA, day.withHour(10), day.withHour(12)));
        System.out.println("CREATE  Naa Dedei, Room A 10:00-12:00 -> booking " + b.bookingId());

        System.out.println("READ    " + bookings.findById(b.bookingId()).orElseThrow());

        bookings.update(b.movedTo(day.withHour(11), day.withHour(13)));
        System.out.println("UPDATE  moved to 11:00-13:00 -> " + bookings.findById(b.bookingId()).orElseThrow());

        try {
            bookings.create(Booking.newBooking(kojo, roomA, day.withHour(12), day.withHour(13)));
            System.out.println("RULE    double booking accepted (unexpected!)");
        } catch (DataAccessException e) {
            System.out.println("RULE    Kojo Anane, Room A 12:00-13:00 refused: "
                    + "double booking=" + e.isDoubleBooking());
        }

        try {
            bookings.create(Booking.newBooking(kojo, roomA, day.withHour(14).withMinute(30), day.withHour(15)));
            System.out.println("RULE    half-hour booking accepted (unexpected!)");
        } catch (DataAccessException e) {
            System.out.println("RULE    booking at 14:30 refused: not whole hours (rule=" + e.isRuleViolation() + ")");
        }

        bookings.cancel(b.bookingId());
        System.out.println("CANCEL  -> " + bookings.findById(b.bookingId()).orElseThrow().status()
                + " (row kept for disputes)");

        Booking kojoBooking = bookings.create(Booking.newBooking(kojo, roomA, day.withHour(12), day.withHour(13)));
        System.out.println("CREATE  Kojo Anane, Room A 12:00-13:00 now accepted (slot freed) -> booking "
                + kojoBooking.bookingId());

        printAuditTrail(db, b.bookingId());

        System.out.println("DELETE  booking " + b.bookingId() + " -> " + bookings.delete(b.bookingId())
                + ", booking " + kojoBooking.bookingId() + " -> " + bookings.delete(kojoBooking.bookingId()));
        System.out.println("READ    after delete: " + bookings.findById(b.bookingId()).isPresent());
    }

    // ------------------------------------------------------------------
    // Small read-only helpers for the demo (parameterized like the DAOs).

    private static int resourceId(Database db, String name) {
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement("SELECT resource_id FROM resource WHERE name = ?")) {
            ps.setString(1, name);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    throw new IllegalStateException("No resource named " + name);
                }
                return rs.getInt(1);
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not look up resource " + name, e);
        }
    }

    /** Shows who changed the booking and when, straight from the audit log. */
    private static void printAuditTrail(Database db, int bookingId) {
        String sql = "SELECT a.action, s.full_name, a.new_values ->> 'start_at' AS start_at, "
                   + "a.new_values ->> 'status' AS status "
                   + "FROM audit_log a JOIN staff s ON s.staff_id = a.changed_by_staff_id "
                   + "WHERE a.table_name = 'booking' AND a.row_pk = ? ORDER BY a.audit_id";
        try (Connection conn = db.connect();
             PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setString(1, Integer.toString(bookingId));
            try (ResultSet rs = ps.executeQuery()) {
                System.out.println("AUDIT   history of booking " + bookingId + ":");
                while (rs.next()) {
                    System.out.printf("          %-6s by %-12s start=%s status=%s%n",
                            rs.getString("action"), rs.getString("full_name"),
                            rs.getString("start_at"), rs.getString("status"));
                }
            }
        } catch (SQLException e) {
            throw new DataAccessException("Could not read the audit log", e);
        }
    }

    private static void heading(String title) {
        System.out.println("\n=== " + title + " ===");
    }

    private Demo() {
    }
}
