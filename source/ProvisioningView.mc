// Provisioning screen (oga-2et, rewritten for API-key-only auth in
// oga-xb1p). One view, nothing to type: the API key comes only from the
// app's `api_key` setting, which the user fills in from the Garmin Connect
// app. There is no text picker, keyboard, menu or other entry path on the
// device, by design.
//
// States (REQ-023):
//   :firstRun     no key in settings, no upgrade notice
//   :upgrade      no key in settings, upgrade notice set (storage held a
//                 sign-in from a build before 0.2.0)
//   :notAKey      the setting is not empty but does not start with os_; no
//                 network request is made. Wins over :upgrade.
//   :checking     a well-formed key is being checked with GET /v1/devices
//   :keyRejected  the API answered 401
//   :error        any other failure, with the OrionError's message
//
// recheck() re-reads the setting and runs the check. It runs on first show,
// on a settings change (OrionSleepApp.onSettingsChanged() reaches this view
// through OrionSleepApp.provisioningView) and on SELECT / ENTER / START /
// LAP / tap. BACK exits the app. On success the key is stored as the
// validated key and the fetched devices are handed to the device list.
using Toybox.Graphics;
using Toybox.Lang;
using Toybox.Math;
using Toybox.System;
using Toybox.WatchUi;

class ProvisioningView extends WatchUi.View {

    private const TEXT_FIRST_RUN = "Create an API key at docs.orionsleep.com/api-keys, then paste it in Orion Sleep's settings in the Garmin Connect app.";
    private const TEXT_UPGRADE = "Orion Sleep now uses Orion's official API and needs an API key. Create one at docs.orionsleep.com/api-keys, then paste it in Orion Sleep's settings in the Garmin Connect app.";
    private const TEXT_NOT_A_KEY = "That's not an Orion API key. Keys start with os_. Copy it again from docs.orionsleep.com/api-keys into Orion Sleep's settings in the Garmin Connect app.";
    private const TEXT_CHECKING = "Checking key…";
    private const FOOTER = "SELECT check again · BACK exit";
    private const FOOTER_CHECKING = "BACK exit";

    private var _state as Lang.Symbol;
    private var _error as OrionError or Null;
    private var _backend as OrionBackend;
    // The well-formed key being checked.
    private var _pendingKey as Lang.String;
    // The key the API last rejected. A settings change that leaves the
    // setting equal to it does not send it again (it would only spend rate
    // budget); SELECT still does.
    private var _rejectedKey as Lang.String or Null;
    // Constructed as :keyRejected: show that state first, do not recheck on
    // show.
    private var _skipFirstCheck as Lang.Boolean;

    function initialize(initial as Lang.Symbol) {
        View.initialize();
        _backend = new OrionBackend();
        _error = null;
        _pendingKey = "";
        _rejectedKey = null;
        _skipFirstCheck = false;
        _state = :firstRun;
        if (initial == :keyRejected) {
            _state = :keyRejected;
            _rejectedKey = AuthState.settingKey();
            _skipFirstCheck = true;
        }
    }

    function onLayout(dc as Graphics.Dc) as Void {
    }

    function onShow() as Void {
        getApp().provisioningView = self;
        if (_skipFirstCheck) {
            _skipFirstCheck = false;
            return;
        }
        recheck();
    }

    function onHide() as Void {
        var app = getApp();
        if (app.provisioningView == self) {
            app.provisioningView = null;
        }
        _backend.cancel();
    }

    function getState() as Lang.Symbol {
        return _state;
    }

    // From OrionSleepApp.onSettingsChanged().
    function onSettingsChanged() as Void {
        var rejected = _rejectedKey;
        if (_state == :keyRejected && rejected != null && rejected.equals(AuthState.settingKey())) {
            return;
        }
        recheck();
    }

    // Re-reads the api_key setting and decides the state; only a
    // well-formed key is sent over the network.
    function recheck() as Void {
        var key = AuthState.settingKey();
        _backend.cancel();
        _error = null;
        if (key.length() == 0) {
            // An empty setting signs out, so the glance stops offering
            // "Tap to control".
            AuthState.clearStoredKey();
            _state = AuthState.upgradeNoticePending() ? :upgrade : :firstRun;
            WatchUi.requestUpdate();
            return;
        }
        if (!AuthState.isWellFormedKey(key)) {
            _state = :notAKey;
            WatchUi.requestUpdate();
            return;
        }
        _state = :checking;
        _pendingKey = key;
        _backend.setKey(key);
        WatchUi.requestUpdate();
        // Nothing after this call: the callback may already have run.
        _backend.listDevices(method(:onValidated));
    }

    function onValidated(result as Lang.Object or Null, error as OrionError or Null) as Void {
        if (error == null) {
            AuthState.storeValidatedKey(_pendingKey);
            var devices = (result != null && result instanceof Lang.Array) ? result as Lang.Array : [] as Lang.Array;
            getApp().showDeviceList(devices);
            return;
        }
        if (error.isUnauthorized()) {
            AuthState.clearStoredKey();
            _rejectedKey = _pendingKey;
            _state = :keyRejected;
        } else {
            System.println("ProvisioningView: check failed, kind " + error.kind);
            _error = error;
            _state = :error;
        }
        WatchUi.requestUpdate();
    }

    function bodyText() as Lang.String {
        if (_state == :upgrade) {
            return TEXT_UPGRADE;
        } else if (_state == :notAKey) {
            return TEXT_NOT_A_KEY;
        } else if (_state == :checking) {
            return TEXT_CHECKING;
        } else if (_state == :keyRejected) {
            return OrionApi.MSG_KEY_REJECTED;
        } else if (_state == :error) {
            var err = _error;
            return err != null ? err.message() : OrionApi.messageFor(OrionApi.KIND_OTHER, 0, null);
        }
        return TEXT_FIRST_RUN;
    }

    // ── Rendering ────────────────────────────────────────────────────────

    function onUpdate(dc as Graphics.Dc) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, 10, Graphics.FONT_MEDIUM, "Orion Sleep", Graphics.TEXT_JUSTIFY_CENTER);

        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(10, 38, width - 10, 38);

        var color = Graphics.COLOR_LT_GRAY;
        if (_state == :keyRejected || _state == :error || _state == :notAKey) {
            color = Graphics.COLOR_ORANGE;
        }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        drawWrapped(dc, bodyText(), 46, height - 30);

        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, height - 24, Graphics.FONT_XTINY,
            _state == :checking ? FOOTER_CHECKING : FOOTER, Graphics.TEXT_JUSTIFY_CENTER);
    }

    // Word-wraps `text` centred between `top` and `bottom`, using each
    // line's own usable width (the chord on round screens), with the
    // largest font that fits.
    private function drawWrapped(dc as Graphics.Dc, text as Lang.String, top as Lang.Number, bottom as Lang.Number) as Void {
        var fonts = [Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY] as Lang.Array<Graphics.FontDefinition>;
        var lines = [] as Lang.Array<Lang.String>;
        var font = Graphics.FONT_XTINY;
        var lineH = Graphics.getFontHeight(font);
        for (var f = 0; f < fonts.size(); f += 1) {
            font = fonts[f];
            lineH = Graphics.getFontHeight(font);
            lines = wrap(dc, text, font, top, lineH);
            if (top + lines.size() * lineH <= bottom) {
                break;
            }
        }
        var y = top;
        var x = dc.getWidth() / 2;
        for (var i = 0; i < lines.size(); i += 1) {
            if (y + lineH > bottom + lineH / 2) {
                break;
            }
            dc.drawText(x, y, font, lines[i], Graphics.TEXT_JUSTIFY_CENTER);
            y += lineH;
        }
    }

    private function wrap(dc as Graphics.Dc, text as Lang.String, font as Graphics.FontDefinition, top as Lang.Number, lineH as Lang.Number) as Lang.Array<Lang.String> {
        var words = splitWords(text);
        var lines = [] as Lang.Array<Lang.String>;
        var line = "";
        var y = top;
        for (var i = 0; i < words.size(); i += 1) {
            var word = words[i];
            var candidate = line.length() == 0 ? word : line + " " + word;
            if (line.length() > 0 && dc.getTextWidthInPixels(candidate, font) > usableWidth(dc, y, lineH)) {
                lines.add(line);
                y += lineH;
                line = word;
            } else {
                line = candidate;
            }
        }
        if (line.length() > 0) {
            lines.add(line);
        }
        return lines;
    }

    // Usable width for a line from y to y + lineH: the full width less a
    // margin on rectangular screens, the shorter chord of the circle on
    // round ones.
    private function usableWidth(dc as Graphics.Dc, y as Lang.Number, lineH as Lang.Number) as Lang.Number {
        var width = dc.getWidth();
        if (System.getDeviceSettings().screenShape != System.SCREEN_SHAPE_ROUND) {
            return width - 16;
        }
        var r = width / 2.0;
        var dTop = (y - r).abs();
        var dBottom = (y + lineH - r).abs();
        var d = dTop > dBottom ? dTop : dBottom;
        if (d >= r) {
            return 0;
        }
        var chord = 2.0 * Math.sqrt(r * r - d * d);
        return (chord - 12).toNumber();
    }

    private function splitWords(text as Lang.String) as Lang.Array<Lang.String> {
        var words = [] as Lang.Array<Lang.String>;
        var rest = text;
        while (rest.length() > 0) {
            var idx = rest.find(" ");
            if (idx == null) {
                words.add(rest);
                break;
            }
            if (idx > 0) {
                var word = rest.substring(0, idx);
                if (word != null) {
                    words.add(word);
                }
            }
            var tail = rest.substring(idx + 1, rest.length());
            rest = tail != null ? tail : "";
        }
        return words;
    }
}

class ProvisioningDelegate extends WatchUi.BehaviorDelegate {

    private var _view as ProvisioningView;

    function initialize(view as ProvisioningView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onBack() as Lang.Boolean {
        System.exit();
    }

    function onSelect() as Lang.Boolean {
        _view.recheck();
        return true;
    }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        _view.recheck();
        return true;
    }

    function onKey(evt as WatchUi.KeyEvent) as Lang.Boolean {
        var key = evt.getKey();
        if (key == WatchUi.KEY_ESC) {
            return onBack();
        } else if (key == WatchUi.KEY_ENTER || key == WatchUi.KEY_START || key == WatchUi.KEY_LAP) {
            _view.recheck();
            return true;
        }
        return false;
    }
}
