package com.thehub.db;

import java.sql.SQLException;
import java.util.logging.Level;
import java.util.logging.Logger;

/**
 * Unchecked wrapper for database errors, so callers are not forced to handle
 * SQLException everywhere, but can still ask what rule was broken.
 *
 * <p>The message carries only our own description and the SQLSTATE code, not
 * the driver's text: for constraint violations that text can include row
 * values such as an email address. The full driver message stays available
 * through {@link #getCause()} and is logged at FINE level for debugging.
 */
public class DataAccessException extends RuntimeException {

    private static final Logger LOG = Logger.getLogger(DataAccessException.class.getName());

    /** PostgreSQL SQLSTATE codes for the rules the schema enforces. */
    private static final String EXCLUSION_VIOLATION = "23P01";   // double booking, overlaps
    private static final String UNIQUE_VIOLATION = "23505";      // e.g. duplicate email
    private static final String FOREIGN_KEY_VIOLATION = "23503"; // NO ACTION foreign keys
    private static final String RESTRICT_VIOLATION = "23001";    // ON DELETE RESTRICT: delete with history
    private static final String CHECK_VIOLATION = "23514";       // e.g. not a whole hour

    public DataAccessException(String message, SQLException cause) {
        super(message + " (SQLSTATE " + cause.getSQLState() + ")", cause);
        LOG.log(Level.FINE, message + " (SQLSTATE " + cause.getSQLState() + ")", cause);
    }

    /** Used when the database answered, but not as expected (no SQLException). */
    public DataAccessException(String message) {
        super(message);
        LOG.fine(message);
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
