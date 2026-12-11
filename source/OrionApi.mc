// Pure pieces of the official Orion Sleep API client (oga-xb1p): the base
// URL, device-id path builders, error classification, the 429 retry
// decision, the user-facing messages and device-list parsing. No
// Communications, WatchUi or Timer here, so every function can be unit
// tested (source/OrionApiTest.mc) without a bed, an account or a network.
//
// API reference: docs.orionsleep.com/api. Errors have the shape
// {"error": {"code": "...", "message": "..."}}; branch on error.code, never
// on error.message, which may change.
using Toybox.Lang;

// A failed call, as the views see it: a kind (one of the OrionApi.KIND_*
// strings), the HTTP status or negative Connect IQ code, and the wait the
// server asked for on a 429 when known. Views show message() and route on
// kind; they never read a status code or a body.
class OrionError {
    var kind as Lang.String;
    var httpCode as Lang.Number;
    var retryAfterSec as Lang.Number or Null;

    function initialize(kind as Lang.String, httpCode as Lang.Number, retryAfterSec as Lang.Number or Null) {
        me.kind = kind;
        me.httpCode = httpCode;
        me.retryAfterSec = retryAfterSec;
    }

    function message() as Lang.String {
        return OrionApi.messageFor(kind, httpCode, retryAfterSec);
    }

    function isUnauthorized() as Lang.Boolean {
        return kind.equals(OrionApi.KIND_UNAUTHORIZED);
    }
}

module OrionApi {

    // The only place the API host appears in source/.
    const BASE_URL = "https://api.orionsleep.com";

    const KIND_UNAUTHORIZED = "unauthorized";
    const KIND_FORBIDDEN = "forbidden";
    const KIND_RATE_LIMITED = "rate_limited";
    const KIND_UNAVAILABLE = "unavailable";
    const KIND_INVALID = "invalid";
    const KIND_NOT_FOUND = "not_found";
    const KIND_CONFLICT = "conflict";
    const KIND_INTERNAL = "internal";
    const KIND_NETWORK = "network";
    const KIND_BAD_RESPONSE = "bad_response";
    const KIND_OTHER = "other";

    // At most this many tries for one logical call that keeps getting 429.
    const MAX_TRIES = 3;
    // A 429 that asks for a longer wait than this is reported at once.
    const MAX_RETRY_WAIT_SEC = 10;

    const MSG_KEY_REJECTED = "Your API key expired or was revoked. Create a new one at docs.orionsleep.com/api-keys and paste it in Orion Sleep's settings in the Garmin Connect app.";
    const MSG_FORBIDDEN = "Your Orion account isn't allowed to do that on this bed.";
    const MSG_RATE_LIMITED = "Too many requests to Orion. Wait a minute and try again.";
    const MSG_UNAVAILABLE = "Orion's service is unavailable. Try again later.";
    const MSG_NETWORK = "No connection. Check Bluetooth and the Garmin Connect app.";

    // ── Paths (device id, never serial number) ────────────────────────────

    function devicesPath() as Lang.String {
        return "/v1/devices";
    }

    function devicePath(deviceId as Lang.String) as Lang.String {
        return "/v1/devices/" + deviceId;
    }

    function zonesPath(deviceId as Lang.String) as Lang.String {
        return "/v1/devices/" + deviceId + "/zones";
    }

    function isSuccess(code as Lang.Number) as Lang.Boolean {
        return code >= 200 && code < 300;
    }

    // ── Error classification ──────────────────────────────────────────────

    // The kind for a response, or null for a 2xx with a Dictionary body.
    // A known error.code in the body wins over the status. Connect IQ's
    // -400..-403 mean a response arrived but could not be processed (bad
    // body or headers, too large, out of memory), so they are bad_response;
    // every other negative code means no connection. Never reads
    // error.message.
    function classifyError(code as Lang.Number, data as Lang.Object or Null) as Lang.String or Null {
        if (isSuccess(code)) {
            if (data != null && data instanceof Lang.Dictionary) {
                return null;
            }
            return KIND_BAD_RESPONSE;
        }
        var bodyCode = errorCode(data);
        if (bodyCode != null) {
            return bodyCode;
        }
        if (code < 0) {
            if (code <= -400 && code >= -403) {
                return KIND_BAD_RESPONSE;
            }
            return KIND_NETWORK;
        }
        if (code == 401) {
            return KIND_UNAUTHORIZED;
        } else if (code == 403) {
            return KIND_FORBIDDEN;
        } else if (code == 429) {
            return KIND_RATE_LIMITED;
        } else if (code == 503) {
            return KIND_UNAVAILABLE;
        } else if (code == 400) {
            return KIND_INVALID;
        } else if (code == 404) {
            return KIND_NOT_FOUND;
        } else if (code == 409) {
            return KIND_CONFLICT;
        } else if (code >= 500 && code < 600) {
            return KIND_INTERNAL;
        }
        return KIND_OTHER;
    }

    // error.code from {"error": {"code": ...}} when it is one of the
    // documented codes, else null.
    function errorCode(data as Lang.Object or Null) as Lang.String or Null {
        if (data == null || !(data instanceof Lang.Dictionary)) {
            return null;
        }
        var err = (data as Lang.Dictionary).get("error");
        if (err == null || !(err instanceof Lang.Dictionary)) {
            return null;
        }
        var c = (err as Lang.Dictionary).get("code");
        if (c == null || !(c instanceof Lang.String)) {
            return null;
        }
        var known = [
            KIND_UNAUTHORIZED, KIND_FORBIDDEN, KIND_RATE_LIMITED, KIND_UNAVAILABLE,
            KIND_INVALID, KIND_NOT_FOUND, KIND_CONFLICT, KIND_INTERNAL
        ] as Lang.Array<Lang.String>;
        for (var i = 0; i < known.size(); i += 1) {
            if (known[i].equals(c)) {
                return known[i];
            }
        }
        return null;
    }

    // ── 429 retry ─────────────────────────────────────────────────────────

    // Connect IQ does not expose response headers, so Retry-After cannot be
    // read on the device. The documented 429 body carries no wait either;
    // this reads error.retry_after or a top-level retry_after in case one is
    // ever added, and otherwise returns null.
    function retryAfterHint(data as Lang.Object or Null) as Lang.Number or Null {
        if (data == null || !(data instanceof Lang.Dictionary)) {
            return null;
        }
        var dict = data as Lang.Dictionary;
        var err = dict.get("error");
        if (err != null && err instanceof Lang.Dictionary) {
            var nested = nonNegativeNumber((err as Lang.Dictionary).get("retry_after"));
            if (nested != null) {
                return nested;
            }
        }
        return nonNegativeNumber(dict.get("retry_after"));
    }

    function nonNegativeNumber(value as Lang.Object or Null) as Lang.Number or Null {
        if (value != null && value instanceof Lang.Number && (value as Lang.Number) >= 0) {
            return value as Lang.Number;
        }
        if (value != null && value instanceof Lang.Float && (value as Lang.Float) >= 0.0) {
            return (value as Lang.Float).toNumber();
        }
        return null;
    }

    // After try number `failedTry` (1-based) got a 429: how many ms to wait
    // before the next try, or -1 to give up and report rate_limited. Gives
    // up after MAX_TRIES tries in total, or when the server asks for more
    // than MAX_RETRY_WAIT_SEC. Without a hint it waits 2 s, then 4 s.
    function retryDelayMs(failedTry as Lang.Number, retryAfterSec as Lang.Number or Null) as Lang.Number {
        if (failedTry >= MAX_TRIES) {
            return -1;
        }
        if (retryAfterSec != null) {
            if (retryAfterSec > MAX_RETRY_WAIT_SEC) {
                return -1;
            }
            var ms = retryAfterSec * 1000;
            return ms < 1000 ? 1000 : ms;
        }
        return failedTry <= 1 ? 2000 : 4000;
    }

    // ── User-facing messages (one place) ──────────────────────────────────

    function messageFor(kind as Lang.String, httpCode as Lang.Number, retryAfterSec as Lang.Number or Null) as Lang.String {
        if (kind.equals(KIND_UNAUTHORIZED)) {
            return MSG_KEY_REJECTED;
        } else if (kind.equals(KIND_FORBIDDEN)) {
            return MSG_FORBIDDEN;
        } else if (kind.equals(KIND_RATE_LIMITED)) {
            if (retryAfterSec != null) {
                return "Too many requests to Orion. Wait " + retryAfterSec + " s and try again.";
            }
            return MSG_RATE_LIMITED;
        } else if (kind.equals(KIND_UNAVAILABLE)) {
            return MSG_UNAVAILABLE;
        } else if (kind.equals(KIND_NETWORK)) {
            return MSG_NETWORK;
        }
        return "Something went wrong (HTTP " + httpCode + "). Try again.";
    }

    // ── Response parsing ──────────────────────────────────────────────────

    // GET /v1/devices body -> the array of device dictionaries. Accepts
    // {"devices": [...]} (the documented shape), the same inside a
    // "response" envelope, or a bare array. Anything else gives [].
    function devicesFromResponse(data as Lang.Object or Null) as Lang.Array {
        var body = unwrap(data);
        if (body instanceof Lang.Array) {
            return body as Lang.Array;
        }
        if (body != null && body instanceof Lang.Dictionary) {
            var devices = (body as Lang.Dictionary).get("devices");
            if (devices != null && devices instanceof Lang.Array) {
                return devices as Lang.Array;
            }
        }
        return [];
    }

    // Returns data.response when present (an envelope), else data.
    function unwrap(data as Lang.Object or Null) as Lang.Object or Null {
        if (data != null && data instanceof Lang.Dictionary) {
            var inner = (data as Lang.Dictionary).get("response");
            if (inner != null && (inner instanceof Lang.Dictionary || inner instanceof Lang.Array)) {
                return inner;
            }
        }
        return data;
    }
}
