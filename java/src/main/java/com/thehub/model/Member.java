package com.thehub.model;

import java.time.LocalDate;

/**
 * A row of hub.member. {@code memberId} is null until the member is saved;
 * {@code lastName}, {@code phone} and {@code companyId} may be null.
 */
public record Member(
        Integer memberId,
        String firstName,
        String lastName,
        String email,
        String phone,
        Integer companyId,
        LocalDate joinedOn,
        String status) {

    /** A new, unsaved, active member. */
    public static Member newMember(String firstName, String lastName, String email, LocalDate joinedOn) {
        return new Member(null, firstName, lastName, email, null, null, joinedOn, "ACTIVE");
    }

    public Member withId(int id) {
        return new Member(id, firstName, lastName, email, phone, companyId, joinedOn, status);
    }

    public Member withPhone(String newPhone) {
        return new Member(memberId, firstName, lastName, email, newPhone, companyId, joinedOn, status);
    }

    public Member withStatus(String newStatus) {
        return new Member(memberId, firstName, lastName, email, phone, companyId, joinedOn, newStatus);
    }

    public String fullName() {
        return lastName == null ? firstName : firstName + " " + lastName;
    }
}
