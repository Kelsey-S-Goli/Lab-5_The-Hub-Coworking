package com.thehub.dao;

import com.thehub.db.DataAccessException;
import com.thehub.model.Member;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** Integration tests against the docker-compose database. Cleans up what it creates. */
class MemberDaoTest {

    private MemberDao members;
    private final List<Integer> created = new ArrayList<>();

    @BeforeEach
    void setUp() {
        members = new MemberDao(TestDatabase.connectOrSkip());
    }

    @AfterEach
    void cleanUp() {
        if (members != null) {            // null when the test was skipped (no database)
            created.forEach(members::delete);
        }
    }

    /** A unique address in the reserved .invalid domain: never a real member. */
    private static String testEmail() {
        return "test-" + UUID.randomUUID() + "@thehub-test.invalid";
    }

    private Member createTestMember() {
        Member m = members.create(Member.newMember("Test", "Member", testEmail(), LocalDate.of(2025, 3, 1)));
        created.add(m.memberId());
        return m;
    }

    @Test
    void createThenReadBack() {
        Member m = createTestMember();

        assertNotNull(m.memberId());
        assertEquals(m, members.findById(m.memberId()).orElseThrow());
    }

    @Test
    void findByEmailIgnoresCase() {
        Member m = createTestMember();

        assertEquals(m.memberId(), members.findByEmail(m.email().toUpperCase()).orElseThrow().memberId());
    }

    @Test
    void updateSavesEveryField() {
        Member m = createTestMember();
        Member changed = m.withPhone("+233 20 111 2222").withStatus("LEFT");

        assertTrue(members.update(changed));
        assertEquals(changed, members.findById(m.memberId()).orElseThrow());
    }

    @Test
    void deleteRemovesTheMember() {
        Member m = members.create(Member.newMember("Test", "Delete", testEmail(), LocalDate.of(2025, 3, 1)));

        assertTrue(members.delete(m.memberId()));
        assertFalse(members.findById(m.memberId()).isPresent());
    }

    @Test
    void sameEmailInOtherCaseIsRefused() {
        Member m = createTestMember();

        DataAccessException e = assertThrows(DataAccessException.class, () ->
                members.create(Member.newMember("Copy", null, m.email().toUpperCase(), LocalDate.now())));
        assertTrue(e.isDuplicate());
    }

    @Test
    void memberWithHistoryCannotBeDeleted() {
        int nii = members.findByEmail("nii@armahdigital.com").orElseThrow().memberId();

        DataAccessException e = assertThrows(DataAccessException.class, () -> members.delete(nii));
        assertTrue(e.isStillReferenced());
    }
}
