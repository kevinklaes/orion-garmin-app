// Unit tests for OrionApi and the device/zone parsing in DeviceModel
// (oga-xb1p): device-id paths, error kinds, the 429 retry decision, the
// distinct messages, and parsing of the official API's device list, device
// state and zones reply. Rows follow the Example Mapping in
// plans/official-api/build/requirements.md. The whole module is (:test).
using Toybox.Lang;
using Toybox.Test;

(:test)
module OrionApiTest {

    function errBody(code as Lang.String) as Lang.Dictionary {
        return { "error" => { "code" => code, "message" => "ignored" } } as Lang.Dictionary;
    }

    function checkKind(logger as Test.Logger, label as Lang.String, code as Lang.Number, data as Lang.Object or Null, expected as Lang.String or Null) as Lang.Boolean {
        var actual = OrionApi.classifyError(code, data);
        var same = (actual == null && expected == null)
            || (actual != null && expected != null && (actual as Lang.String).equals(expected as Lang.String));
        if (!same) {
            logger.error(label + ": expected " + expected + ", got " + actual);
            return false;
        }
        return true;
    }

    function checkDelay(logger as Test.Logger, failedTry as Lang.Number, hint as Lang.Number or Null, expected as Lang.Number) as Lang.Boolean {
        var actual = OrionApi.retryDelayMs(failedTry, hint);
        if (actual != expected) {
            logger.error("try " + failedTry + ", hint " + hint + ": expected " + expected + ", got " + actual);
            return false;
        }
        return true;
    }

    function exampleDevice() as Lang.Dictionary {
        return {
            "id" => "dev_123",
            "serial_number" => "SN9",
            "name" => "Bed",
            "zones" => [{ "id" => "zone_a" }, { "id" => "zone_b" }],
            "temperature_range" => { "min" => 10, "max" => 45 },
            "permissions" => { "role" => "owner" }
        } as Lang.Dictionary;
    }

    function exampleZones() as Lang.Array {
        return [
            { "id" => "zone_a", "temp" => 20.5, "on" => true },
            { "id" => "zone_b", "temp" => 18, "on" => false }
        ];
    }

    // ── Paths (REQ-006) ──────────────────────────────────────────────────

    (:test)
    function pathsUseDeviceId(logger as Test.Logger) as Lang.Boolean {
        var devices = DeviceModel.devicesFromArray([exampleDevice()]);
        if (devices.size() != 1) {
            logger.error("example device not parsed");
            return false;
        }
        var device = devices[0];
        var state = OrionApi.devicePath(device.id);
        var zones = OrionApi.zonesPath(device.id);
        var ok = state.equals("/v1/devices/dev_123") && zones.equals("/v1/devices/dev_123/zones")
            && OrionApi.devicesPath().equals("/v1/devices");
        if (!ok) {
            logger.error("paths: " + state + ", " + zones);
        }
        if (state.find("SN9") != null || zones.find("SN9") != null) {
            logger.error("serial number appears in a path");
            ok = false;
        }
        // The host itself is asserted by the AC-01 grep (one definition in
        // OrionApi.mc); here only that it is https with no trailing slash.
        if (OrionApi.BASE_URL.find("https://") != 0 || OrionApi.BASE_URL.find("/v1") != null) {
            logger.error("base URL must be https and must not carry a path");
            ok = false;
        }
        return ok;
    }

    // ── Error kinds (REQ-040) ────────────────────────────────────────────

    (:test)
    function errorKindRows(logger as Test.Logger) as Lang.Boolean {
        var ok = checkKind(logger, "401 unauthorized body", 401, errBody("unauthorized"), OrionApi.KIND_UNAUTHORIZED);
        ok = checkKind(logger, "401 empty body", 401, null, OrionApi.KIND_UNAUTHORIZED) && ok;
        ok = checkKind(logger, "403 forbidden", 403, errBody("forbidden"), OrionApi.KIND_FORBIDDEN) && ok;
        ok = checkKind(logger, "429 rate_limited", 429, errBody("rate_limited"), OrionApi.KIND_RATE_LIMITED) && ok;
        ok = checkKind(logger, "503 unavailable", 503, errBody("unavailable"), OrionApi.KIND_UNAVAILABLE) && ok;
        ok = checkKind(logger, "-104 no connection", -104, null, OrionApi.KIND_NETWORK) && ok;
        ok = checkKind(logger, "-300 timeout", -300, null, OrionApi.KIND_NETWORK) && ok;
        ok = checkKind(logger, "-400 unreadable body", -400, null, OrionApi.KIND_BAD_RESPONSE) && ok;
        ok = checkKind(logger, "-403 out of memory", -403, null, OrionApi.KIND_BAD_RESPONSE) && ok;
        ok = checkKind(logger, "400 invalid", 400, errBody("invalid"), OrionApi.KIND_INVALID) && ok;
        ok = checkKind(logger, "404", 404, null, OrionApi.KIND_NOT_FOUND) && ok;
        ok = checkKind(logger, "409", 409, null, OrionApi.KIND_CONFLICT) && ok;
        ok = checkKind(logger, "500", 500, null, OrionApi.KIND_INTERNAL) && ok;
        ok = checkKind(logger, "502", 502, null, OrionApi.KIND_INTERNAL) && ok;
        ok = checkKind(logger, "418", 418, null, OrionApi.KIND_OTHER) && ok;
        ok = checkKind(logger, "200 string body", 200, "not json", OrionApi.KIND_BAD_RESPONSE) && ok;
        ok = checkKind(logger, "200 null body", 200, null, OrionApi.KIND_BAD_RESPONSE) && ok;
        ok = checkKind(logger, "200 dictionary", 200, { "zones" => [] }, null) && ok;
        return ok;
    }

    // error.code wins over the status; an unknown code or a message alone
    // falls back to the status.
    (:test)
    function errorCodeOverridesStatus(logger as Test.Logger) as Lang.Boolean {
        var ok = checkKind(logger, "400 with unauthorized code", 400, errBody("unauthorized"), OrionApi.KIND_UNAUTHORIZED);
        ok = checkKind(logger, "500 with unavailable code", 500, errBody("unavailable"), OrionApi.KIND_UNAVAILABLE) && ok;
        ok = checkKind(logger, "403 with unknown code", 403, errBody("brand_new_code"), OrionApi.KIND_FORBIDDEN) && ok;
        ok = checkKind(logger, "401 message only", 401,
            { "error" => { "message" => "forbidden" } }, OrionApi.KIND_UNAUTHORIZED) && ok;
        return ok;
    }

    // ── Retry decision (REQ-041) ─────────────────────────────────────────

    (:test)
    function retryDecisionRows(logger as Test.Logger) as Lang.Boolean {
        var ok = checkDelay(logger, 1, 3, 3000);
        ok = checkDelay(logger, 1, null, 2000) && ok;
        ok = checkDelay(logger, 2, null, 4000) && ok;
        ok = checkDelay(logger, 2, 5, 5000) && ok;
        ok = checkDelay(logger, 3, null, -1) && ok;
        ok = checkDelay(logger, 3, 1, -1) && ok;
        ok = checkDelay(logger, 1, 60, -1) && ok;
        ok = checkDelay(logger, 1, 10, 10000) && ok;
        ok = checkDelay(logger, 1, 11, -1) && ok;
        return ok;
    }

    (:test)
    function retryHintFromBody(logger as Test.Logger) as Lang.Boolean {
        var ok = true;
        if (OrionApi.retryAfterHint(errBody("rate_limited")) != null) {
            logger.error("hint from a body without retry_after");
            ok = false;
        }
        if (OrionApi.retryAfterHint({ "error" => { "code" => "rate_limited", "retry_after" => 3 } }) != 3) {
            logger.error("error.retry_after not read");
            ok = false;
        }
        if (OrionApi.retryAfterHint({ "retry_after" => 60 }) != 60) {
            logger.error("top-level retry_after not read");
            ok = false;
        }
        if (OrionApi.retryAfterHint({ "retry_after" => -1 }) != null || OrionApi.retryAfterHint(null) != null) {
            logger.error("negative or null hint accepted");
            ok = false;
        }
        return ok;
    }

    // ── Messages (REQ-042) ───────────────────────────────────────────────

    (:test)
    function messagesAreDistinct(logger as Test.Logger) as Lang.Boolean {
        var msgs = [
            OrionApi.messageFor(OrionApi.KIND_FORBIDDEN, 403, null),
            OrionApi.messageFor(OrionApi.KIND_RATE_LIMITED, 429, null),
            OrionApi.messageFor(OrionApi.KIND_UNAVAILABLE, 503, null),
            OrionApi.messageFor(OrionApi.KIND_NETWORK, -104, null)
        ] as Lang.Array<Lang.String>;
        var ok = true;
        for (var i = 0; i < msgs.size(); i += 1) {
            if (msgs[i].length() == 0) {
                logger.error("message " + i + " is empty");
                ok = false;
            }
            for (var j = i + 1; j < msgs.size(); j += 1) {
                if (msgs[i].equals(msgs[j])) {
                    logger.error("messages " + i + " and " + j + " are the same");
                    ok = false;
                }
            }
        }
        return ok;
    }

    (:test)
    function messageDetails(logger as Test.Logger) as Lang.Boolean {
        var ok = true;
        var withWait = OrionApi.messageFor(OrionApi.KIND_RATE_LIMITED, 429, 60);
        if (withWait.find("60 s") == null) {
            logger.error("rate-limit message lacks the wait: " + withWait);
            ok = false;
        }
        var generic = OrionApi.messageFor(OrionApi.KIND_INVALID, 400, null);
        if (generic.find("HTTP 400") == null) {
            logger.error("generic message lacks the status: " + generic);
            ok = false;
        }
        var rejected = OrionApi.messageFor(OrionApi.KIND_UNAUTHORIZED, 401, null);
        if (rejected.length() == 0 || rejected.find("docs.orionsleep.com/api-keys") == null) {
            logger.error("key-rejected text missing the api-keys address");
            ok = false;
        }
        var err = new OrionError(OrionApi.KIND_UNAVAILABLE, 503, null);
        if (!err.message().equals(OrionApi.messageFor(OrionApi.KIND_UNAVAILABLE, 503, null)) || err.isUnauthorized()) {
            logger.error("OrionError.message() does not match messageFor()");
            ok = false;
        }
        return ok;
    }

    // ── Device list parsing (REQ-003) ────────────────────────────────────

    (:test)
    function deviceListParsing(logger as Test.Logger) as Lang.Boolean {
        var noId = { "serial_number" => "SN1", "name" => "No id" } as Lang.Dictionary;
        var noSerial = { "id" => "dev_456", "name" => "No serial", "zones" => [{ "id" => "zone_a" }] } as Lang.Dictionary;
        var body = {
            "devices" => [exampleDevice(), noId, noSerial],
            "shared_with" => []
        } as Lang.Dictionary;
        var devices = DeviceModel.devicesFromArray(OrionApi.devicesFromResponse(body));
        var ok = true;
        if (devices.size() != 2) {
            logger.error("expected 2 devices, got " + devices.size());
            return false;
        }
        var d0 = devices[0];
        if (!d0.id.equals("dev_123") || !d0.serialNumber.equals("SN9") || !d0.name.equals("Bed")
                || d0.zoneIds.size() != 2 || d0.tempMin != 10.0 || d0.tempMax != 45.0) {
            logger.error("example device parsed wrongly");
            ok = false;
        }
        var d1 = devices[1];
        if (!d1.id.equals("dev_456") || !d1.serialNumber.equals("")) {
            logger.error("device without serial_number parsed wrongly");
            ok = false;
        }
        if (OrionApi.devicesFromResponse({ "response" => body }).size() != 3) {
            logger.error("response envelope not unwrapped");
            ok = false;
        }
        if (OrionApi.devicesFromResponse([exampleDevice()]).size() != 1) {
            logger.error("bare array not accepted");
            ok = false;
        }
        if (OrionApi.devicesFromResponse("nope").size() != 0 || OrionApi.devicesFromResponse(null).size() != 0) {
            logger.error("junk body did not give []");
            ok = false;
        }
        return ok;
    }

    // ── Zone parsing (REQ-004, REQ-005) ──────────────────────────────────

    function checkExampleZones(logger as Test.Logger, label as Lang.String, data as Lang.Dictionary) as Lang.Boolean {
        var zones = DeviceModel.zonesFromLiveJson(data);
        if (zones.size() != 2) {
            logger.error(label + ": expected 2 zones, got " + zones.size());
            return false;
        }
        var a = zones[0];
        var b = zones[1];
        var ok = a.id.equals("zone_a") && a.on && a.temp == 20.5
            && b.id.equals("zone_b") && !b.on && b.temp == 18.0;
        if (!ok) {
            logger.error(label + ": zones parsed wrongly");
        }
        return ok;
    }

    (:test)
    function zoneParsingOfStateAndReply(logger as Test.Logger) as Lang.Boolean {
        var state = {
            "zones" => exampleZones(),
            "status" => { "online" => false },
            "water_fill" => "unknown"
        } as Lang.Dictionary;
        var reply = { "success" => true, "zones" => exampleZones() } as Lang.Dictionary;
        var ok = checkExampleZones(logger, "state", state);
        ok = checkExampleZones(logger, "PUT reply", reply) && ok;
        return ok;
    }
}
