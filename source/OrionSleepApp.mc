// Orion Sleep — Connect IQ app entry point (oga-fsf, oga-xb1p).
//
// getInitialView() first runs the stored-auth migration
// (AuthState.migrateOnLaunch(): clears sign-in state from builds before
// 0.2.0 and sets the upgrade notice), then routes: a validated key that
// still equals the api_key setting goes straight to the device list;
// anything else opens the provisioning screen, which checks the setting at
// once. getGlanceView() only reads stored state and never migrates.
//
// Navigation: every view swap after launch goes through showProvisioning(),
// showDeviceList() or handleUnauthorized(), all with WatchUi.switchToView().
// When the control view was pushed on top of the device list, the list
// stays underneath; that is harmless because BACK on the provisioning
// screen and on the list exits the app, so the stale list is never shown.
using Toybox.Application;
using Toybox.Lang;
using Toybox.WatchUi;

class OrionSleepApp extends Application.AppBase {

    // The visible provisioning screen, if any. Set and cleared by that
    // view's onShow()/onHide(), so onSettingsChanged() can reach it.
    var provisioningView as ProvisioningView or Null;
    // True once the full app (not just the glance) has started.
    private var _appStarted as Lang.Boolean;

    function initialize() {
        AppBase.initialize();
        provisioningView = null;
        _appStarted = false;
    }

    function onStart(state) {
    }

    function onStop(state) {
    }

    function getInitialView() {
        _appStarted = true;
        AuthState.migrateOnLaunch();
        var stored = AuthState.storedKey();
        if (stored != null && stored.equals(AuthState.settingKey())) {
            var listView = new DeviceListView(null);
            return [listView, new DeviceListDelegate(listView)];
        }
        var view = new ProvisioningView(:auto);
        return [view, new ProvisioningDelegate(view)];
    }

    function getGlanceView() {
        return [new OrionGlanceView()];
    }

    // A newly pasted key is picked up without pressing anything. While the
    // device list or control view is open, a change that leaves the key as
    // it was (for example primary_side) only redraws.
    function onSettingsChanged() {
        if (_appStarted) {
            var view = provisioningView;
            if (view != null) {
                view.onSettingsChanged();
            } else {
                var action = AuthState.settingsChangeAction(AuthState.settingKey(), AuthState.storedKey());
                if (action == :clearAndProvision) {
                    AuthState.clearStoredKey();
                    showProvisioning(:auto);
                } else if (action == :provision) {
                    showProvisioning(:auto);
                }
            }
        }
        WatchUi.requestUpdate();
    }

    // ── Navigation helpers ───────────────────────────────────────────────

    // `initial` is :auto (check the setting at once) or :keyRejected.
    function showProvisioning(initial as Lang.Symbol) as Void {
        var view = new ProvisioningView(initial);
        WatchUi.switchToView(view, new ProvisioningDelegate(view), WatchUi.SLIDE_IMMEDIATE);
    }

    // `preloaded` is the device list the provisioning check already
    // fetched, so the list does not fetch it again; null makes the list
    // fetch. A single device opens its control view directly.
    function showDeviceList(preloaded as Lang.Array or Null) as Void {
        if (preloaded != null) {
            var devices = DeviceModel.devicesFromArray(preloaded);
            if (devices.size() == 1) {
                var controlView = new DeviceControlView(devices[0]);
                WatchUi.switchToView(controlView, new DeviceControlDelegate(controlView, true), WatchUi.SLIDE_IMMEDIATE);
                return;
            }
        }
        var view = new DeviceListView(preloaded);
        WatchUi.switchToView(view, new DeviceListDelegate(view), WatchUi.SLIDE_IMMEDIATE);
    }

    // A call made with the stored key got 401: forget the key and show the
    // key-rejected screen. The upgrade notice is not set by this.
    function handleUnauthorized() as Void {
        AuthState.clearStoredKey();
        showProvisioning(:keyRejected);
    }
}

function getApp() as OrionSleepApp {
    return Application.getApp() as OrionSleepApp;
}
