package com.thehub.db;

import java.sql.SQLException;

/**
 * Unchecked wrapper for database errors, so callers are not forced to handle
 * SQLException everywhere, but can still ask what rule was broken.
 */
public class DataAccessException extends RuntimeException {

    /** PostgreSQL SQLSTATE codes for the rules the schema enforces. */
    private static final String EXCLUSION_VIOLATION = "23P01";   // double booking, overlaps
    private static final String UNIQUE_VIOLATION = "23505";      // e.g. duplicate email
    private static final String FOREIGN_KEY_VIOLATION = "23503"; // NO ACTION foreign keys
    private static final String RESTRICT_VIOLATION = "23001";    // ON DELETE RESTRICT: delete with history
    private static final String CHECK_VIOLATION = "23514";       // e.g. not a whole hour

    public DataAccessException(String message, SQLException cause) {
        super(message + ": " + cause.getMessage(), cause);
    }

    public String sqlState() {
        return getCause() instanceof SQLException e ? e.getSQLState() : null;
    }

    public boolean isDoubleBooking() {
        return EXCLUSION_VIOLATION.equals(sqlState());
    }

    public boolean isDuplicate() {
        return UNIQUE_VIOLATION.equals(sqlState());
    }

    public boolean isStillReferenced() {
        String state = sqlState();
        return RESTRICT_VIOLATION.equals(state) || FOREIGN_KEY_VIOLATION.equals(state);
    }

    public boolean isRuleViolation() {
        return CHECK_VIOLATION.equals(sqlState());
    }
}
