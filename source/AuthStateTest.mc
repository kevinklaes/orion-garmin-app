// Unit tests for AuthState (oga-xb1p): key format, the stored-state
// classifier, the settings-change decision and the launch migration. Rows
// follow the Example Mapping in plans/official-api/build/requirements.md.
// Test keys are obviously fake (os_test_...). The whole module is (:test),
// so none of it is in a normal build. Run: docs/TESTING.md, "Unit tests".
using Toybox.Application;
using Toybox.Lang;
using Toybox.Test;

(:test)
module AuthStateTest {

    function checkWellFormed(logger as Test.Logger, raw as Lang.Object or Null, label as Lang.String, expected as Lang.Boolean) as Lang.Boolean {
        var actual = AuthState.isWellFormedKey(AuthState.normalizeKey(raw));
        if (actual != expected) {
            logger.error("key " + label + ": expected well-formed=" + expected + ", got " + actual);
            return false;
        }
        return true;
    }

    function checkClass(
        logger as Test.Logger,
        label as Lang.String,
        method as Lang.Object or Null,
        token as Lang.Object or Null,
        refresh as Lang.Object or Null,
        expires as Lang.Object or Null,
        expected as Lang.Symbol
    ) as Lang.Boolean {
        var actual = AuthState.classify(method, token, refresh, expires);
        if (actual != expected) {
            logger.error(label + ": expected " + expected.toString() + ", got " + actual.toString());
            return false;
        }
        return true;
    }

    function checkAction(logger as Test.Logger, label as Lang.String, setting as Lang.String, stored as Lang.String or Null, expected as Lang.Symbol) as Lang.Boolean {
        var actual = AuthState.settingsChangeAction(setting, stored);
        if (actual != expected) {
            logger.error(label + ": expected " + expected.toString() + ", got " + actual.toString());
            return false;
        }
        return true;
    }

    // ── Key format (REQ-011) ─────────────────────────────────────────────

    (:test)
    function keyFormatRows(logger as Test.Logger) as Lang.Boolean {
        var ok = checkWellFormed(logger, "os_test_abc123", "os_test_abc123", true);
        ok = checkWellFormed(logger, "  os_test_abc123\n", "padded", true) && ok;
        ok = checkWellFormed(logger, "", "empty", false) && ok;
        ok = checkWellFormed(logger, null, "null", false) && ok;
        ok = checkWellFormed(logger, "abc123", "abc123", false) && ok;
        ok = checkWellFormed(logger, "OS_test_abc", "OS_test_abc", false) && ok;
        ok = checkWellFormed(logger, "os_", "os_ alone", true) && ok;
        ok = checkWellFormed(logger, "x os_test_abc", "prefix not at start", false) && ok;
        ok = checkWellFormed(logger, 42, "a number", false) && ok;
        return ok;
    }

    (:test)
    function normalizeKeyTrims(logger as Test.Logger) as Lang.Boolean {
        var rows = [
            ["  os_test_abc123\n", "os_test_abc123"],
            ["\tos_test_abc\r\n", "os_test_abc"],
            ["os_test_abc", "os_test_abc"],
            ["   ", ""],
            ["", ""],
            ["os_ test", "os_ test"]
        ] as Lang.Array<Lang.Array<Lang.String> >;
        var ok = true;
        for (var i = 0; i < rows.size(); i += 1) {
            var actual = AuthState.normalizeKey(rows[i][0]);
            if (!actual.equals(rows[i][1])) {
                logger.error("row " + i + ": got '" + actual + "'");
                ok = false;
            }
        }
        if (!AuthState.normalizeKey(null).equals("")) {
            logger.error("null did not normalise to empty");
            ok = false;
        }
        return ok;
    }

    // ── Launch classification (REQ-020) ──────────────────────────────────

    (:test)
    function classificationRows(logger as Test.Logger) as Lang.Boolean {
        var ok = checkClass(logger, "nothing", null, null, null, null, :clean);
        ok = checkClass(logger, "otp session", "otp", "jwt.access", "jwt.refresh", 1800000000, :legacy) && ok;
        ok = checkClass(logger, "api_key without os_", "api_key", "abc123", null, null, :legacy) && ok;
        ok = checkClass(logger, "api_key with os_", "api_key", "os_test_live", null, null, :current) && ok;
        ok = checkClass(logger, "refresh token only", null, null, "jwt.refresh", null, :legacy) && ok;
        ok = checkClass(logger, "expiry only", null, null, null, 0, :legacy) && ok;
        ok = checkClass(logger, "method otp only", "otp", null, null, null, :legacy) && ok;
        ok = checkClass(logger, "os_ key, no method", null, "os_test_live", null, null, :current) && ok;
        ok = checkClass(logger, "os_ key plus refresh", "api_key", "os_test_live", "jwt.refresh", null, :legacy) && ok;
        ok = checkClass(logger, "empty strings", "", "", "", "", :clean) && ok;
        ok = checkClass(logger, "non-string token", null, 12345, null, null, :legacy) && ok;
        return ok;
    }

    // "Upgrade marker only" (second launch, no key yet) is :clean: the
    // marker is not auth state, so it stays and the upgrade screen shows.
    (:test)
    function markerOnlyIsClean(logger as Test.Logger) as Lang.Boolean {
        return AuthState.classify(null, null, null, null) == :clean;
    }

    // ── Settings change (REQ-026) ────────────────────────────────────────

    (:test)
    function settingsChangeRows(logger as Test.Logger) as Lang.Boolean {
        var ok = checkAction(logger, "unchanged", "os_test_one", "os_test_one", :none);
        ok = checkAction(logger, "replaced", "os_test_two", "os_test_one", :provision) && ok;
        ok = checkAction(logger, "cleared", "", "os_test_one", :clearAndProvision) && ok;
        ok = checkAction(logger, "malformed", "abc", "os_test_one", :provision) && ok;
        ok = checkAction(logger, "new key, nothing stored", "os_test_one", null, :provision) && ok;
        ok = checkAction(logger, "empty, nothing stored", "", null, :clearAndProvision) && ok;
        return ok;
    }

    // ── Storage round trip (REQ-020, REQ-021) ────────────────────────────

    function storageNames() as Lang.Array<Lang.String> {
        return [
            AuthState.LEGACY_METHOD,
            AuthState.STORAGE_KEY,
            AuthState.LEGACY_REFRESH,
            AuthState.LEGACY_EXPIRES,
            AuthState.STORAGE_UPGRADE
        ] as Lang.Array<Lang.String>;
    }

    function snapshot() as Lang.Array {
        var names = storageNames();
        var values = new [names.size()];
        for (var i = 0; i < names.size(); i += 1) {
            values[i] = Application.Storage.getValue(names[i]);
        }
        return values;
    }

    function restore(values as Lang.Array) as Void {
        var names = storageNames();
        for (var i = 0; i < names.size(); i += 1) {
            var v = values[i];
            if (v == null) {
                Application.Storage.deleteValue(names[i]);
            } else {
                Application.Storage.setValue(names[i], v as Application.PropertyValueType);
            }
        }
    }

    // Seeds legacy keys, runs the migration, checks the result, then puts
    // back whatever the simulator had, so later smoke checks are not
    // affected.
    (:test)
    function migrationClearsLegacyAndSetsMarker(logger as Test.Logger) as Lang.Boolean {
        var saved = snapshot();
        var ok = true;
        try {
            Application.Storage.setValue(AuthState.LEGACY_METHOD, "otp");
            Application.Storage.setValue(AuthState.STORAGE_KEY, "jwt.access");
            Application.Storage.setValue(AuthState.LEGACY_REFRESH, "jwt.refresh");
            Application.Storage.setValue(AuthState.LEGACY_EXPIRES, 1800000000);
            Application.Storage.deleteValue(AuthState.STORAGE_UPGRADE);

            AuthState.migrateOnLaunch();

            var legacy = [AuthState.LEGACY_METHOD, AuthState.STORAGE_KEY, AuthState.LEGACY_REFRESH, AuthState.LEGACY_EXPIRES] as Lang.Array<Lang.String>;
            for (var i = 0; i < legacy.size(); i += 1) {
                if (Application.Storage.getValue(legacy[i]) != null) {
                    logger.error(legacy[i] + " survived the migration");
                    ok = false;
                }
            }
            if (!AuthState.upgradeNoticePending()) {
                logger.error("upgrade marker not set");
                ok = false;
            }
            if (AuthState.hasUsableStoredKey()) {
                logger.error("hasUsableStoredKey() true after migration");
                ok = false;
            }

            // Second launch with only the marker: nothing changes.
            AuthState.migrateOnLaunch();
            if (!AuthState.upgradeNoticePending()) {
                logger.error("marker lost on second launch");
                ok = false;
            }

            // A clean key store keeps the marker; validating removes it.
            AuthState.clearStoredKey();
            if (!AuthState.upgradeNoticePending()) {
                logger.error("clearStoredKey() removed the marker");
                ok = false;
            }
            AuthState.storeValidatedKey("os_test_valid");
            if (AuthState.upgradeNoticePending()) {
                logger.error("storeValidatedKey() left the marker");
                ok = false;
            }
            if (!AuthState.hasUsableStoredKey()) {
                logger.error("hasUsableStoredKey() false for a stored os_ key");
                ok = false;
            }
            var stored = AuthState.storedKey();
            if (stored == null || !(stored as Lang.String).equals("os_test_valid")) {
                logger.error("storedKey() did not return the validated key");
                ok = false;
            }

            // A current key is left alone by the migration.
            AuthState.migrateOnLaunch();
            if (AuthState.storedKey() == null || AuthState.upgradeNoticePending()) {
                logger.error("migration changed a current key");
                ok = false;
            }
        } catch (e) {
            logger.error("exception: " + e.getErrorMessage());
            ok = false;
        }
        restore(saved);
        return ok;
    }
}
