// Unit tests for the control view's SELECT / ENTER / tap handling (REQ-050,
// oga-8eg, oga-x91): on the full-screen error, onConfirm() retries the read
// and does not toggle power; otherwise it toggles power. A fake backend
// records the calls and never replies, so no request leaves the simulator.
// Run with a --unit-test build and `monkeydo <prg> <device> -t`; see
// docs/TESTING.md.
using Toybox.Lang;
using Toybox.Test;

(:test)
class RecordingBackend extends OrionBackend {
    var stateCalls as Lang.Number;
    var zoneCalls as Lang.Number;

    function initialize() {
        OrionBackend.initialize();
        stateCalls = 0;
        zoneCalls = 0;
    }

    function getDeviceState(deviceId as Lang.String, callback as Lang.Method) as Void {
        stateCalls += 1;
    }

    function setZones(deviceId as Lang.String, zones as Lang.Array, callback as Lang.Method) as Void {
        zoneCalls += 1;
    }

    function cancel() as Void {
    }
}

(:test)
module DeviceControlViewTest {

    // A view with both zones loaded (all off) and the fake backend in place.
    function loadedView(backend as RecordingBackend) as DeviceControlView {
        var view = PrimarySideTest.newControlView();
        view.setBackendForTest(backend);
        view.onLiveLoaded(PrimarySideTest.liveJson(["zone_a", "zone_b"]), null);
        return view;
    }

    (:test)
    function confirmOnErrorRetriesAndDoesNotToggle(logger as Test.Logger) as Lang.Boolean {
        var backend = new RecordingBackend();
        var view = loadedView(backend);
        var zone = view.getSelectedZone();
        view.onLiveLoaded(null, new OrionError(OrionApi.KIND_UNAVAILABLE, 503, null));
        view.onConfirm();
        var ok = true;
        if (backend.stateCalls != 1) {
            logger.error("expected 1 state read, got " + backend.stateCalls);
            ok = false;
        }
        if (backend.zoneCalls != 0) {
            logger.error("expected no zone write, got " + backend.zoneCalls);
            ok = false;
        }
        if (zone == null || zone.on) {
            logger.error("power was toggled on the error screen");
            ok = false;
        }
        return ok;
    }

    (:test)
    function confirmWithoutErrorTogglesPower(logger as Test.Logger) as Lang.Boolean {
        var backend = new RecordingBackend();
        var view = loadedView(backend);
        view.onConfirm();
        var zone = view.getSelectedZone();
        var ok = true;
        if (zone == null || !zone.on) {
            logger.error("power was not toggled");
            ok = false;
        }
        if (backend.zoneCalls != 1 || backend.stateCalls != 0) {
            logger.error("expected 1 zone write and no read, got " + backend.zoneCalls + " and " + backend.stateCalls);
            ok = false;
        }
        return ok;
    }
}
