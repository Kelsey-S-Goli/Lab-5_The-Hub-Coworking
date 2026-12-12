package com.thehub.dao;

import com.thehub.db.DataAccessException;
import com.thehub.db.Database;
import com.thehub.model.Booking;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.time.LocalTime;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.util.ArrayList;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Integration tests against the docker-compose database. Bookings are made
 * on a far-future weekday so they cannot clash with real ones, and every
 * booking a test creates is deleted afterwards.
 */
class BookingDaoTest {

    private static final ZoneId HUB_ZONE = ZoneId.of("Africa/Accra");
    private static final LocalDate TEST_DAY = LocalDate.of(2099, 2, 2);   // a Monday

    private BookingDao bookings;
    private int naa;
    private int kojo;
    private int roomB;
    private final List<Integer> created = new ArrayList<>();

    @BeforeEach
    void setUp() {
        Database db = TestDatabase.connectOrSkip();
        bookings = new BookingDao(db);
        MemberDao members = new MemberDao(db);
        naa = members.findByEmail("naa.dedei@example.com").orElseThrow().memberId();
        kojo = members.findByEmail("kojo.anane@example.com").orElseThrow().memberId();
        roomB = new ResourceDao(db).findIdByName("Room B").orElseThrow();
    }

    @AfterEach
    void cleanUp() {
        if (bookings != null) {           // null when the test was skipped (no database)
            created.forEach(bookings::delete);
        }
    }

    private static OffsetDateTime at(int hour) {
        return ZonedDateTime.of(TEST_DAY, LocalTime.of(hour, 0), HUB_ZONE).toOffsetDateTime();
    }

    private Booking book(int memberId, int fromHour, int toHour) {
        Booking b = bookings.create(Booking.newBooking(memberId, roomB, at(fromHour), at(toHour)));
        created.add(b.bookingId());
        return b;
    }

    @Test
    void createReadUpdateDelete() {
        Booking b = book(naa, 9, 10);
        assertEquals(b, bookings.findById(b.bookingId()).orElseThrow().withId(b.bookingId()));

        Booking moved = b.movedTo(at(10), at(12));
        assertTrue(bookings.update(moved));
        assertEquals(at(12).toInstant(), bookings.findById(b.bookingId()).orElseThrow().endAt().toInstant());

        assertTrue(bookings.delete(b.bookingId()));
        assertFalse(bookings.findById(b.bookingId()).isPresent());
    }

    @Test
    void overlappingBookingOfTheSameRoomIsRefused() {
        book(naa, 13, 15);

        DataAccessException e = assertThrows(DataAccessException.class, () -> book(kojo, 14, 15));
        assertTrue(e.isDoubleBooking());
    }

    @Test
    void cancellingFreesTheSlot() {
        Booking b = book(naa, 15, 16);
        assertTrue(bookings.cancel(b.bookingId()));

        Booking again = book(kojo, 15, 16);
        assertEquals("CONFIRMED", again.status());
    }

    @Test
    void halfHourBookingIsRefused() {
        DataAccessException e = assertThrows(DataAccessException.class, () ->
                bookings.create(Booking.newBooking(naa, roomB, at(9).plusMinutes(30), at(10))));
        assertTrue(e.isRuleViolation());
    }

    @Test
    void findByMemberOverlappingIncludesBookingsThatStartedEarlier() {
        Booking b = book(naa, 10, 12);

        List<Booking> found = bookings.findByMemberOverlapping(naa, at(11), at(13));
        assertTrue(found.stream().anyMatch(x -> x.bookingId().equals(b.bookingId())));
    }
}
