package com.thehub.demo;

import com.thehub.dao.AuditDao;
import com.thehub.dao.BookingDao;
import com.thehub.dao.MemberDao;
import com.thehub.dao.ResourceDao;
import com.thehub.db.DataAccessException;
import com.thehub.db.Database;
import com.thehub.db.DbConfig;
import com.thehub.model.Booking;
import com.thehub.model.Member;

import java.time.DayOfWeek;
import java.time.LocalDate;
import java.time.LocalTime;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.time.ZonedDateTime;

/**
 * Exercises the data-access layer from plain Java: full CRUD on members and
 * bookings, plus the rules the database enforces (case-insensitive unique
 * email, no double booking, history kept).
 *
 * <p>It only ever deletes rows it created itself in this run (try/finally),
 * so it can never remove real data.
 *
 * <p>Needs the seeded database (03_seed.sql creates the staff member below).
 * Run from the java/ folder: {@code mvn -q compile exec:java}
 */
public final class Demo {

    /** Seeded by 03_seed.sql; every change is audited under this staff member. */
    private static final String STAFF_EMAIL = "manager@thehub.example";

    /** The .invalid domain is reserved and can never be a real member's address. */
    private static final String DEMO_EMAIL = "demo.member@thehub-demo.invalid";

    private static final ZoneId HUB_ZONE = ZoneId.of("Africa/Accra");

    /** A Monday far in the future, so demo bookings cannot clash with real ones. */
    private static final LocalDate DEMO_DAY = LocalDate.of(2099, 1, 5);

    public static void main(String[] args) {
        Database db = Database.forStaff(DbConfig.fromEnvironment(), STAFF_EMAIL);
        System.out.println("Connected as staff member " + db.staffId() + " via " + db.config().url());

        memberCrud(new MemberDao(db));
        bookingCrud(new MemberDao(db), new BookingDao(db), new ResourceDao(db), new AuditDao(db));

        System.out.println("\nDemo finished.");
    }

    // ------------------------------------------------------------------
    private static void memberCrud(MemberDao members) {
        heading("MEMBER: create, read, update, delete");

        if (members.findByEmail(DEMO_EMAIL).isPresent()) {
            System.out.println("A member with the demo email already exists; not touching it. "
                    + "Remove it by hand, then run the demo again.");
            return;
        }

        Member demo = members.create(Member.newMember("Demo", "Member", DEMO_EMAIL, DEMO_DAY));
        try {
            System.out.println("CREATE  " + demo);

            System.out.println("READ    by id:    " + members.findById(demo.memberId()).orElseThrow());
            System.out.println("READ    by email (any case): "
                    + members.findByEmail(DEMO_EMAIL.toUpperCase()).map(Member::fullName).orElse("not found"));
            System.out.println("READ    all:      " + members.findAll().size() + " members");

            boolean updated = members.update(demo.withPhone("+233 20 000 0000").withStatus("SUSPENDED"));
            System.out.println("UPDATE  phone and status -> " + updated + ": "
                    + members.findById(demo.memberId()).orElseThrow());

            try {
                members.create(Member.newMember("Demo", "Duplicate", DEMO_EMAIL.toUpperCase(), DEMO_DAY));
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
        } finally {
            System.out.println("DELETE  " + demo.fullName() + " -> " + members.delete(demo.memberId())
                    + "; still there? " + members.findById(demo.memberId()).isPresent());
        }
    }

    // ------------------------------------------------------------------
    private static void bookingCrud(MemberDao members, BookingDao bookings, ResourceDao resources, AuditDao audit) {
        heading("BOOKING: create, read, update, cancel, delete (on " + DEMO_DAY + ")");

        int naa = members.findByEmail("naa.dedei@example.com").orElseThrow().memberId();
        int kojo = members.findByEmail("kojo.anane@example.com").orElseThrow().memberId();
        int roomA = resources.findIdByName("Room A").orElseThrow();

        Booking naaBooking = bookings.create(Booking.newBooking(naa, roomA, at(10), at(12)));
        Booking kojoBooking = null;
        try {
            System.out.println("CREATE  Naa Dedei, Room A 10:00-12:00 -> booking " + naaBooking.bookingId());
            System.out.println("READ    " + bookings.findById(naaBooking.bookingId()).orElseThrow());

            bookings.update(naaBooking.movedTo(at(11), at(13)));
            System.out.println("UPDATE  moved to 11:00-13:00 -> "
                    + bookings.findById(naaBooking.bookingId()).orElseThrow());

            System.out.println("READ    Naa's bookings overlapping 12:00-12:30: "
                    + bookings.findByMemberOverlapping(naa, at(12), at(12).plusMinutes(30)).size()
                    + " (the 11:00-13:00 booking started before the window but runs into it)");

            try {
                bookings.create(Booking.newBooking(kojo, roomA, at(12), at(13)));
                System.out.println("RULE    double booking accepted (unexpected!)");
            } catch (DataAccessException e) {
                System.out.println("RULE    Kojo Anane, Room A 12:00-13:00 refused: "
                        + "double booking=" + e.isDoubleBooking());
            }

            try {
                bookings.create(Booking.newBooking(kojo, roomA, at(14).plusMinutes(30), at(15)));
                System.out.println("RULE    half-hour booking accepted (unexpected!)");
            } catch (DataAccessException e) {
                System.out.println("RULE    booking at 14:30 refused: not whole hours (rule=" + e.isRuleViolation() + ")");
            }

            bookings.cancel(naaBooking.bookingId());
            System.out.println("CANCEL  -> " + bookings.findById(naaBooking.bookingId()).orElseThrow().status()
                    + " (row kept for disputes)");

            kojoBooking = bookings.create(Booking.newBooking(kojo, roomA, at(12), at(13)));
            System.out.println("CREATE  Kojo Anane, Room A 12:00-13:00 now accepted (slot freed) -> booking "
                    + kojoBooking.bookingId());

            System.out.println("AUDIT   history of booking " + naaBooking.bookingId() + ":");
            for (AuditDao.AuditEntry entry : audit.historyOf("booking", naaBooking.bookingId())) {
                System.out.printf("          %-6s by %-12s %s%n", entry.action(), entry.changedBy(), entry.changes());
            }
        } finally {
            System.out.println("DELETE  booking " + naaBooking.bookingId() + " -> "
                    + bookings.delete(naaBooking.bookingId())
                    + (kojoBooking == null ? ""
                       : ", booking " + kojoBooking.bookingId() + " -> " + bookings.delete(kojoBooking.bookingId())));
            System.out.println("READ    after delete: " + bookings.findById(naaBooking.bookingId()).isPresent());
        }
    }

    // ------------------------------------------------------------------

    /** The given whole hour on the demo day, in the Hub's own time zone. */
    private static OffsetDateTime at(int hour) {
        if (DEMO_DAY.getDayOfWeek() == DayOfWeek.SATURDAY || DEMO_DAY.getDayOfWeek() == DayOfWeek.SUNDAY) {
            throw new IllegalStateException("The demo day should be a weekday");
        }
        return ZonedDateTime.of(DEMO_DAY, LocalTime.of(hour, 0), HUB_ZONE).toOffsetDateTime();
    }

    private static void heading(String title) {
        System.out.println("\n=== " + title + " ===");
    }

    private Demo() {
    }
}
