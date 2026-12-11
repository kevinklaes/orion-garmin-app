// Stored auth state for the official Orion API (oga-xb1p).
//
// The only way a key gets into the app is the `api_key` setting, which the
// user fills in from the Garmin Connect app (Application.Properties; device
// code never writes it). Once a key has been checked with GET /v1/devices it
// is kept in Application.Storage as the validated key.
//
// Storage holds at most:
//   orion_access_token    the validated key (starts with os_)
//   orion_upgrade_notice  true while an upgrading user still has to set a key
//
// Builds before 0.2.0 could also leave a sign-in method, a refresh token and
// an expiry behind, or a key that does not start with os_. Those are
// "legacy" state: migrateOnLaunch() deletes them on the next launch and sets
// the upgrade marker, so the provisioning screen explains what changed. The
// legacy names below exist only so the classifier can see them and the
// migration can delete them; new code never writes them.
//
// Everything here uses Toybox.Lang and Toybox.Application only (no WatchUi,
// no Communications), so the glance and a future background service can call
// it. Nothing here logs a key value.
using Toybox.Application;
using Toybox.Lang;
using Toybox.System;

module AuthState {

    const KEY_PREFIX = "os_";
    const SETTING_KEY = "api_key";

    const STORAGE_KEY = "orion_access_token";
    const STORAGE_UPGRADE = "orion_upgrade_notice";

    // Legacy names, read by the classifier and deleted by the migration.
    const LEGACY_METHOD = "orion_auth_method";
    const LEGACY_REFRESH = "orion_refresh_token";
    const LEGACY_EXPIRES = "orion_expires_at";
    const LEGACY_METHOD_OTP = "otp";

    // ── Key format (pure) ────────────────────────────────────────────────

    // Trims leading and trailing spaces, tabs, CR and LF. Anything that is
    // not a String becomes "".
    function normalizeKey(raw as Lang.Object or Null) as Lang.String {
        if (raw == null || !(raw instanceof Lang.String)) {
            return "";
        }
        var s = raw as Lang.String;
        var chars = s.toCharArray();
        var start = 0;
        var end = chars.size();
        while (start < end && isBlank(chars[start])) {
            start += 1;
        }
        while (end > start && isBlank(chars[end - 1])) {
            end -= 1;
        }
        if (start == 0 && end == chars.size()) {
            return s;
        }
        var trimmed = s.substring(start, end);
        return trimmed != null ? trimmed as Lang.String : "";
    }

    function isBlank(c as Lang.Char) as Lang.Boolean {
        var n = c.toNumber();
        return n == 32 || n == 9 || n == 10 || n == 13;
    }

    // Non-empty and starts with os_ (case-sensitive). A value that fails
    // this is never sent over the network.
    function isWellFormedKey(key as Lang.String) as Lang.Boolean {
        return key.length() > 0 && key.find(KEY_PREFIX) == 0;
    }

    // ── Stored-state classification (pure) ───────────────────────────────

    // Takes the raw stored values and returns :clean (nothing stored),
    // :current (a stored os_ key and no legacy sign-in state) or :legacy
    // (method "otp", any refresh or expiry value, or a stored token that is
    // not an os_ key). An empty string counts as absent. A leftover method
    // "api_key" next to an os_ key is not legacy state.
    function classify(
        method as Lang.Object or Null,
        accessToken as Lang.Object or Null,
        refreshToken as Lang.Object or Null,
        expiresAt as Lang.Object or Null
    ) as Lang.Symbol {
        if (isPresent(refreshToken) || isPresent(expiresAt)) {
            return :legacy;
        }
        if (method != null && method instanceof Lang.String && (method as Lang.String).equals(LEGACY_METHOD_OTP)) {
            return :legacy;
        }
        if (!isPresent(accessToken)) {
            return :clean;
        }
        if (accessToken instanceof Lang.String && isWellFormedKey(accessToken as Lang.String)) {
            return :current;
        }
        return :legacy;
    }

    function isPresent(value as Lang.Object or Null) as Lang.Boolean {
        if (value == null) {
            return false;
        }
        if (value instanceof Lang.String) {
            return (value as Lang.String).length() > 0;
        }
        return true;
    }

    // ── Settings change (pure) ───────────────────────────────────────────

    // What a settings change means while the device list or control view
    // is open: :none when the stored key still equals the setting (for
    // example only primary_side changed), :clearAndProvision when the
    // setting is empty (the user signed out from the Garmin Connect app),
    // and :provision for any other value (a new key to check, or a value
    // that is not a key).
    function settingsChangeAction(settingValue as Lang.String, stored as Lang.String or Null) as Lang.Symbol {
        if (settingValue.length() == 0) {
            return :clearAndProvision;
        }
        if (stored != null && (stored as Lang.String).equals(settingValue)) {
            return :none;
        }
        return :provision;
    }

    // ── Storage and settings accessors ───────────────────────────────────

    function readClass() as Lang.Symbol {
        return classify(
            Application.Storage.getValue(LEGACY_METHOD),
            Application.Storage.getValue(STORAGE_KEY),
            Application.Storage.getValue(LEGACY_REFRESH),
            Application.Storage.getValue(LEGACY_EXPIRES)
        );
    }

    // Runs on every app launch before the first view is chosen. A no-op
    // unless legacy state is found; then all stored auth state is deleted
    // and the upgrade marker is set.
    function migrateOnLaunch() as Void {
        var cls = readClass();
        if (cls != :legacy) {
            return;
        }
        Application.Storage.deleteValue(LEGACY_METHOD);
        Application.Storage.deleteValue(STORAGE_KEY);
        Application.Storage.deleteValue(LEGACY_REFRESH);
        Application.Storage.deleteValue(LEGACY_EXPIRES);
        Application.Storage.setValue(STORAGE_UPGRADE, true);
        System.println("AuthState: cleared legacy sign-in state, upgrade notice set");
    }

    // True only for a stored os_ key with no legacy state. Reads Storage
    // only; no network I/O. This is the glance's signed-in check.
    function hasUsableStoredKey() as Lang.Boolean {
        return readClass() == :current;
    }

    // The validated key, or null when none is stored.
    function storedKey() as Lang.String or Null {
        var value = Application.Storage.getValue(STORAGE_KEY);
        if (value != null && value instanceof Lang.String && (value as Lang.String).length() > 0) {
            return value as Lang.String;
        }
        return null;
    }

    // Called after GET /v1/devices accepted the key. Also ends the upgrade
    // notice.
    function storeValidatedKey(key as Lang.String) as Void {
        Application.Storage.setValue(STORAGE_KEY, key);
        Application.Storage.deleteValue(STORAGE_UPGRADE);
        System.println("AuthState: stored validated key (" + key.length() + " chars)");
    }

    // Removes the validated key only. Never touches the upgrade marker.
    function clearStoredKey() as Void {
        Application.Storage.deleteValue(STORAGE_KEY);
    }

    function upgradeNoticePending() as Lang.Boolean {
        var value = Application.Storage.getValue(STORAGE_UPGRADE);
        return value != null && value instanceof Lang.Boolean && (value as Lang.Boolean);
    }

    // The trimmed api_key setting, or "" when it is unset or unreadable.
    function settingKey() as Lang.String {
        var raw = null;
        try {
            raw = Application.Properties.getValue(SETTING_KEY);
        } catch (e) {
            raw = null;
        }
        return normalizeKey(raw);
    }
}
