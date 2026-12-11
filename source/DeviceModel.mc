// Device + zone models for the device list/control UI (oga-8m6).
//
// Parses the official Orion API shapes (docs.orionsleep.com/api):
// GET /v1/devices items, and the zones in GET /v1/devices/{device_id} and
// the PUT /v1/devices/{device_id}/zones reply. `id` (the device id) is what
// every state and control path uses; `serialNumber` is display-only and may
// be "" when the API leaves it out.
using Toybox.Application;
using Toybox.Lang;

class OrionDevice {
    var id as Lang.String;
    var serialNumber as Lang.String;
    var name as Lang.String;
    var model as Lang.String;
    var tempMin as Lang.Float;
    var tempMax as Lang.Float;
    var zoneIds as Lang.Array<Lang.String>;

    function initialize(
        id as Lang.String,
        serialNumber as Lang.String,
        name as Lang.String,
        model as Lang.String,
        tempMin as Lang.Float,
        tempMax as Lang.Float,
        zoneIds as Lang.Array<Lang.String>
    ) {
        me.id = id;
        me.serialNumber = serialNumber;
        me.name = name;
        me.model = model;
        me.tempMin = tempMin;
        me.tempMax = tempMax;
        me.zoneIds = zoneIds;
    }
}

class OrionZone {
    var id as Lang.String;
    var on as Lang.Boolean;
    var temp as Lang.Float;

    function initialize(id as Lang.String, on as Lang.Boolean, temp as Lang.Float) {
        me.id = id;
        me.on = on;
        me.temp = temp;
    }
}

module DeviceModel {

    // GET /v1/devices item -> OrionDevice. Returns null without a string
    // `id`: a device that cannot be addressed is not worth listing.
    function fromDeviceJson(item as Lang.Dictionary) as OrionDevice or Null {
        var id = stringOrNull(item.get("id"));
        if (id == null || (id as Lang.String).length() == 0) {
            return null;
        }
        var serialNumber = stringOrDefault(item.get("serial_number"), "");
        var name = stringOrDefault(item.get("name"), "Orion Bed");
        var model = stringOrDefault(item.get("model"), "");

        // Defaults mirror climate.py's OrionZoneClimate fallback (min=10, max=45).
        var tempMin = 10.0;
        var tempMax = 45.0;
        var range = item.get("temperature_range");
        if (range != null && range instanceof Lang.Dictionary) {
            var rangeDict = range as Lang.Dictionary;
            tempMin = floatOrDefault(rangeDict.get("min"), tempMin);
            tempMax = floatOrDefault(rangeDict.get("max"), tempMax);
        }

        var zoneIds = [] as Lang.Array<Lang.String>;
        var zones = item.get("zones");
        if (zones != null && zones instanceof Lang.Array) {
            var arr = zones as Lang.Array;
            for (var i = 0; i < arr.size(); i += 1) {
                var z = arr[i];
                if (z instanceof Lang.Dictionary) {
                    var zid = stringOrNull((z as Lang.Dictionary).get("id"));
                    if (zid != null) {
                        zoneIds.add(zid);
                    }
                } else if (z instanceof Lang.String) {
                    zoneIds.add(z as Lang.String);
                }
            }
        }

        return new OrionDevice(id as Lang.String, serialNumber, name, model, tempMin, tempMax, zoneIds);
    }

    function devicesFromArray(items as Lang.Array) as Lang.Array<OrionDevice> {
        var devices = [] as Lang.Array<OrionDevice>;
        for (var i = 0; i < items.size(); i += 1) {
            var item = items[i];
            if (item instanceof Lang.Dictionary) {
                var device = fromDeviceJson(item as Lang.Dictionary);
                if (device != null) {
                    devices.add(device);
                }
            }
        }
        return devices;
    }

    // Device state (GET /v1/devices/{device_id}) or the zones reply
    // (PUT /v1/devices/{device_id}/zones) -> per-zone on/off + target temp
    // in °C. Shape: {"zones": [{"id","temp","on"}, ...], ...}; other fields
    // (status, water_fill, success) are ignored.
    function zonesFromLiveJson(data as Lang.Dictionary) as Lang.Array<OrionZone> {
        var zones = [] as Lang.Array<OrionZone>;
        var raw = data.get("zones");
        if (raw == null || !(raw instanceof Lang.Array)) {
            return zones;
        }
        var arr = raw as Lang.Array;
        for (var i = 0; i < arr.size(); i += 1) {
            var z = arr[i];
            if (!(z instanceof Lang.Dictionary)) {
                continue;
            }
            var zd = z as Lang.Dictionary;
            var id = stringOrNull(zd.get("id"));
            if (id == null) {
                continue;
            }
            var on = false;
            var onVal = zd.get("on");
            if (onVal != null && onVal instanceof Lang.Boolean) {
                on = onVal as Lang.Boolean;
            }
            var temp = floatOrDefault(zd.get("temp"), 0.0);
            zones.add(new OrionZone(id, on, temp));
        }
        return zones;
    }

    // "zone_a" -> "Zone A"; falls back to the raw id for unrecognised shapes.
    function zoneLabel(id as Lang.String) as Lang.String {
        if (id.length() > 5 && id.substring(0, 5).equals("zone_")) {
            return "Zone " + id.substring(5, id.length()).toUpper();
        }
        return id;
    }

    // ── Primary side (oga-ep7) ───────────────────────────────────────────
    // The "Primary side" app setting (resources/settings: primary_side,
    // 0 = side A, 1 = side B) decides which zone the app shows first. These
    // four functions are the only code that knows about the setting. They
    // use Toybox.Lang and Toybox.Application only, so the glance and a
    // background service can call them (oga-6bf).

    const PRIMARY_SIDE_PROPERTY = "primary_side";
    const ZONE_A_ID = "zone_a";
    const ZONE_B_ID = "zone_b";

    // The zone id of the user's primary side. Reads the setting on every
    // call (no caching) and never throws: anything unexpected means side A.
    function primaryZoneId() as Lang.String {
        var value = null;
        try {
            value = Application.Properties.getValue(PRIMARY_SIDE_PROPERTY);
        } catch (e) {
            value = null;
        }
        return zoneIdForSide(value);
    }

    // Pure mapping from the stored setting value to a zone id. Only the
    // number 1 means side B.
    function zoneIdForSide(value as Lang.Object or Null) as Lang.String {
        if (value != null && value instanceof Lang.Number && (value as Lang.Number) == 1) {
            return ZONE_B_ID;
        }
        return ZONE_A_ID;
    }

    // Index of the zone to show first: the primary side's zone if the bed
    // reports it, otherwise the first zone.
    function primaryZoneIndex(zones as Lang.Array<OrionZone>) as Lang.Number {
        return zoneIndexForId(zones, primaryZoneId());
    }

    // Pure core of primaryZoneIndex(). Returns 0 when zoneId is absent or
    // the list is empty.
    function zoneIndexForId(zones as Lang.Array<OrionZone>, zoneId as Lang.String) as Lang.Number {
        for (var i = 0; i < zones.size(); i += 1) {
            if (zones[i].id.equals(zoneId)) {
                return i;
            }
        }
        return 0;
    }

    function stringOrNull(value as Lang.Object or Null) as Lang.String or Null {
        if (value != null && value instanceof Lang.String) {
            return value as Lang.String;
        }
        return null;
    }

    function stringOrDefault(value as Lang.Object or Null, fallback as Lang.String) as Lang.String {
        var s = stringOrNull(value);
        return s != null ? s : fallback;
    }

    function floatOrDefault(value as Lang.Object or Null, fallback as Lang.Float) as Lang.Float {
        if (value != null && value instanceof Lang.Float) {
            return value as Lang.Float;
        }
        if (value != null && value instanceof Lang.Number) {
            return (value as Lang.Number).toFloat();
        }
        if (value != null && value instanceof Lang.Double) {
            return (value as Lang.Double).toFloat();
        }
        return fallback;
    }
}
