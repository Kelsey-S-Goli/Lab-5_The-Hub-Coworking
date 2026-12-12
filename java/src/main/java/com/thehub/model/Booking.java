package com.thehub.model;

import java.time.OffsetDateTime;

/**
 * A row of hub.booking: one resource, for one member, over whole hours.
 * {@code bookingId} is null until the booking is saved.
 */
public record Booking(
        Integer bookingId,
        int memberId,
        int resourceId,
        OffsetDateTime startAt,
        OffsetDateTime endAt,
        String status) {

    /** A new, unsaved, confirmed booking. */
    public static Booking newBooking(int memberId, int resourceId, OffsetDateTime startAt, OffsetDateTime endAt) {
        return new Booking(null, memberId, resourceId, startAt, endAt, "CONFIRMED");
    }

    public Booking withId(int id) {
        return new Booking(id, memberId, resourceId, startAt, endAt, status);
    }

    public Booking movedTo(OffsetDateTime newStart, OffsetDateTime newEnd) {
        return new Booking(bookingId, memberId, resourceId, newStart, newEnd, status);
    }
}
