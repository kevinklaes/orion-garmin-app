// The one class the views use to reach a bed service (oga-xb1p).
//
// This is the seam for a second backend (oga-2cx, Ember & Tide): its public
// surface names intents, not HTTP, and every callback is
// (result as Lang.Object or Null, error as OrionError or Null), where the
// error carries a kind (OrionApi.KIND_*) and a display message. Results are
// normalised shapes that another backend must produce too:
//   listDevices     Array of device dictionaries with id, name, zones,
//                   temperature_range (parsed by DeviceModel.devicesFromArray)
//   getDeviceState  Dictionary with zones [{id, temp, on}, ...]
//   setZones        the same Dictionary shape, from the write's reply
// No view builds a URL, reads a status code or parses an error body.
//
// The backend is UI-free: on an unauthorized error it only reports it. The
// views send the user to the key-rejected screen (OrionSleepApp's
// handleUnauthorized()). One call at a time; a new call or cancel() drops
// the previous call's reply.
using Toybox.Lang;

class OrionBackend {

    private var _client as OrionClient;
    private var _callback as Lang.Method or Null;

    // Starts with the validated key from Storage (reads Storage only; no
    // network I/O).
    function initialize() {
        _callback = null;
        _client = new OrionClient(method(:onClientResponse));
        _client.setKey(AuthState.storedKey());
    }

    // Used by the provisioning screen to check a candidate key.
    function setKey(key as Lang.String or Null) as Void {
        _client.setKey(key);
    }

    function listDevices(callback as Lang.Method) as Void {
        _callback = callback;
        _client.listDevices();
    }

    function getDeviceState(deviceId as Lang.String, callback as Lang.Method) as Void {
        _callback = callback;
        _client.getDeviceState(deviceId);
    }

    function setZones(deviceId as Lang.String, zones as Lang.Array, callback as Lang.Method) as Void {
        _callback = callback;
        _client.putZones(deviceId, zones);
    }

    // The caller has left: drop the reply and any scheduled retry.
    function cancel() as Void {
        _callback = null;
        _client.cancel();
    }

    function onClientResponse(result as Lang.Object or Null, error as OrionError or Null) as Void {
        var callback = _callback;
        _callback = null;
        if (callback != null) {
            callback.invoke(result, error);
        }
    }
}
