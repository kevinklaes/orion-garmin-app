// HTTP layer for the official Orion Sleep API (oga-xb1p).
//
// Base URL, paths, error kinds, retry decisions and messages come from the
// pure OrionApi module; this class only sends requests and routes the
// replies. Every request goes to OrionApi.BASE_URL with
// `Authorization: Bearer <key>` and JSON in both directions. Devices are
// addressed by their `id` from GET /v1/devices, never by serial number:
//
//   listDevices()          GET /v1/devices
//   getDeviceState(id)     GET /v1/devices/{device_id}
//   putZones(id, zones)    PUT /v1/devices/{device_id}/zones  {"zones": [...]}
//
// Callback: (result as Lang.Object or Null, error as OrionError or Null).
// The device list result is an Array of device dictionaries; state and the
// zones reply are a Dictionary with `zones`.
//
// One logical call at a time. Each call gets a generation number, passed to
// makeWebRequest as :context. A new call or cancel() bumps the generation,
// and a reply whose generation is stale is dropped (an in-flight request
// cannot be aborted on Connect IQ).
//
// 429 is retried automatically, at most OrionApi.MAX_TRIES tries in total,
// after OrionApi.retryDelayMs(). Connect IQ does not expose response
// headers, so Retry-After cannot be read; the wait is 2 s then 4 s unless
// the body carries a hint. The retry Timer is created only when a retry is
// scheduled and dropped when the call ends or is cancelled, so normal use
// adds no running timer. Nothing else is retried automatically.
//
// Log lines show the method, the path template and the status only. The key
// and the headers are never logged.
using Toybox.Communications;
using Toybox.Lang;
using Toybox.System;
using Toybox.Timer;

class OrionClient {

    private var _callback as Lang.Method;
    private var _key as Lang.String or Null;
    private var _generation as Lang.Number;

    // The current call, kept so a 429 retry can send it again.
    private var _op as Lang.Symbol;
    private var _httpMethod as Communications.HttpRequestMethod;
    private var _path as Lang.String;
    private var _logPath as Lang.String;
    private var _body as Lang.Dictionary or Null;
    private var _try as Lang.Number;
    private var _retryTimer as Timer.Timer or Null;

    function initialize(callback as Lang.Method) {
        _callback = callback;
        _key = null;
        _generation = 0;
        _op = :none;
        _httpMethod = Communications.HTTP_REQUEST_METHOD_GET;
        _path = "";
        _logPath = "";
        _body = null;
        _try = 1;
        _retryTimer = null;
    }

    function setKey(key as Lang.String or Null) as Void {
        _key = key;
    }

    function listDevices() as Void {
        start(:devices, Communications.HTTP_REQUEST_METHOD_GET, OrionApi.devicesPath(), "/v1/devices", null);
    }

    function getDeviceState(deviceId as Lang.String) as Void {
        start(:state, Communications.HTTP_REQUEST_METHOD_GET, OrionApi.devicePath(deviceId), "/v1/devices/{id}", null);
    }

    // `zones` is an array of {"id" => "zone_a", "temp"? => 20.5, "on"? => true}.
    function putZones(deviceId as Lang.String, zones as Lang.Array) as Void {
        start(:zones, Communications.HTTP_REQUEST_METHOD_PUT, OrionApi.zonesPath(deviceId), "/v1/devices/{id}/zones", { "zones" => zones });
    }

    // Drops the reply of the call in flight and any scheduled retry.
    function cancel() as Void {
        _generation += 1;
        stopRetryTimer();
    }

    private function start(
        op as Lang.Symbol,
        httpMethod as Communications.HttpRequestMethod,
        path as Lang.String,
        logPath as Lang.String,
        body as Lang.Dictionary or Null
    ) as Void {
        cancel();
        _op = op;
        _httpMethod = httpMethod;
        _path = path;
        _logPath = logPath;
        _body = body;
        _try = 1;
        send();
    }

    private function send() as Void {
        var key = _key;
        if (key == null || key.length() == 0) {
            // No key means no request at all; report it as a rejected key.
            _callback.invoke(null, new OrionError(OrionApi.KIND_UNAUTHORIZED, 0, null));
            return;
        }
        var options = {
            :method => _httpMethod,
            :headers => {
                "Authorization" => "Bearer " + key,
                "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON
            },
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
            :context => _generation
        };
        System.println("OrionClient: " + methodName() + " " + _logPath + " (try " + _try + ")");
        Communications.makeWebRequest(OrionApi.BASE_URL + _path, _body, options, method(:onResponse));
    }

    function onResponse(responseCode as Lang.Number, data as Lang.Dictionary or Lang.String or Null, context as Lang.Object) as Void {
        if (!(context instanceof Lang.Number) || (context as Lang.Number) != _generation) {
            System.println("OrionClient: dropped stale " + methodName() + " response " + responseCode);
            return;
        }
        System.println("OrionClient: " + methodName() + " " + _logPath + " response " + responseCode);

        if (OrionApi.isSuccess(responseCode)) {
            deliverSuccess(responseCode, data);
            return;
        }

        var kind = OrionApi.classifyError(responseCode, data);
        if (kind == null) {
            kind = OrionApi.KIND_OTHER;
        }
        var hint = OrionApi.retryAfterHint(data);
        if (kind.equals(OrionApi.KIND_RATE_LIMITED)) {
            var delay = OrionApi.retryDelayMs(_try, hint);
            if (delay >= 0) {
                _try += 1;
                scheduleRetry(delay);
                return;
            }
        }
        _callback.invoke(null, new OrionError(kind as Lang.String, responseCode, hint));
    }

    private function deliverSuccess(responseCode as Lang.Number, data as Lang.Object or Null) as Void {
        if (_op == :devices) {
            if (data != null && (data instanceof Lang.Dictionary || data instanceof Lang.Array)) {
                _callback.invoke(OrionApi.devicesFromResponse(data), null);
                return;
            }
        } else {
            var body = OrionApi.unwrap(data);
            if (body != null && body instanceof Lang.Dictionary) {
                _callback.invoke(body, null);
                return;
            }
        }
        _callback.invoke(null, new OrionError(OrionApi.KIND_BAD_RESPONSE, responseCode, null));
    }

    private function scheduleRetry(delayMs as Lang.Number) as Void {
        System.println("OrionClient: 429, retrying in " + delayMs + " ms");
        stopRetryTimer();
        var timer = new Timer.Timer();
        _retryTimer = timer;
        timer.start(method(:onRetryTimer), delayMs, false);
    }

    // Timer callback. Public so method(:onRetryTimer) can reach it.
    function onRetryTimer() as Void {
        _retryTimer = null;
        send();
    }

    private function stopRetryTimer() as Void {
        var timer = _retryTimer;
        if (timer != null) {
            timer.stop();
            _retryTimer = null;
        }
    }

    private function methodName() as Lang.String {
        return _httpMethod == Communications.HTTP_REQUEST_METHOD_PUT ? "PUT" : "GET";
    }
}
