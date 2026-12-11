# Orion Garmin App — Design (oga-fsf)

Connect IQ **Device App** (not a widget, not a data field) to control an
Orion Sleep smart mattress topper from a Garmin watch or Edge bike computer.
This document captures the exploration + design work done for oga-fsf, and
the implementation beads filed from it.

## Sources used

- **Orion Sleep API contract**: Orion's official API reference at
  `https://docs.orionsleep.com/api` (authentication, devices, errors, rate
  limits, list devices, get device state, set zones). Since 0.2.0 this is
  the only contract the app follows. Before 0.2.0 the app was a port of the
  `home_assistant_orion_integration` repo's `api.py`, which used an
  unofficial host and serial-number paths; nothing of that remains.
- **Connect IQ project-structure precedent**: `GarminMerge` repo
  (`git@github.com:kevinklaes/GarminMerge.git`, local checkout
  `~/Sites/GarminMerge/mayor/rig`) — a real, shipping, store-track Connect IQ
  project by the same author. `manifest.xml`/`monkey.jungle`,
  `docs/TRANSPORT.md`, `docs/STORE_PUBLICATION.md`, `PRIVACY.md`, and the
  `source/` file layout (App entry, REST client, auth view, model, list/
  delegate views).

## App type: Device App, not widget

GarminMerge deliberately uses `type="widget"` on Edge because its whole
value proposition is being reachable **mid-activity** (the Apps/Device-App
menu is unreachable while an activity is recording; the swipeable
widget/glance loop is). That constraint doesn't apply here: bed control is a
bedtime action, not something a rider needs mid-ride. `manifest.xml` in this
repo therefore declares `type="watch-app"` (Device App) — explicitly
launched from the Apps menu, which better matches "open the app, control the
bed, close it" than living in the glance swipe loop. If a future bead wants a
glance-style "bed is on / off" preview, that can be added the same way
GarminMerge added `getGlanceView()` without changing the base app type.

## Multi-device-family support (watch + Edge)

The manifest targets both watch and Edge products:

| Product | Family | Display | Resolution |
|---|---|---|---|
| `fenix7` | Watch | MIP | 260×260 |
| `venu3` | Watch | AMOLED | 454×454 |
| `edge840` | Edge | LCD | 246×322 |
| `edge1040` | Edge | LCD | 282×470 |

This is a representative starter set, not exhaustive — expand `manifest.xml`
as needed. **Verified for real**: the locally installed Connect IQ SDK
9.2.0 confirms all four support the `watchApp` appType this manifest
declares (checked each product's `compiler.json` under the SDK's `Devices/`
directory), and `monkeyc` **successfully built** the scaffolding in this
repo for all four (`fenix7`, `venu3`, `edge840`, `edge1040`) — see "Build
verification" below. Re-check product ids against the SDK's `Devices/`
listing periodically; Garmin adds/renames devices over time.

Because screen shapes/resolutions vary this much (square-ish round watch
faces vs. tall rectangular Edge screens) and touch support differs by
device, all views must lay out from `dc.getWidth()`/`dc.getHeight()` at
runtime rather than fixed coordinates (`StatusView.mc` already does this),
and all input must go through `WatchUi.BehaviorDelegate`'s
`onKey`/`onSelect`/`onTap`/`onSwipe` rather than device-specific branches —
exactly the pattern GarminMerge's `PRListView`/`PRListDelegate` already use
for Edge's button+touch mix.

### Build verification

```
SDK 9.2.0, monkeyc -f monkey.jungle -d <device> -y <throwaway dev key>
fenix7:   BUILD SUCCESSFUL
venu3:    BUILD SUCCESSFUL (launcher icon scaled — see below)
edge840:  BUILD SUCCESSFUL (launcher icon scaled — see below)
edge1040: BUILD SUCCESSFUL
```

The launcher icon (`resources/drawables/launcher_icon.png`) is a **plain
placeholder circle**, 40×40 — real branded artwork per device-family icon
size (venu3 wants 70×70, edge840 wants 35×35) is store-publication work, not
scaffolding; monkeyc auto-scales in the meantime and only warns.

## Auth: API key only (0.2.0, oga-xb1p)

The app signs in with one thing: an Orion API key the user creates at
`docs.orionsleep.com/api-keys` and pastes into Orion Sleep's settings **in
the Garmin Connect app**. Keys start with `os_`. Every request sends it as
`Authorization: Bearer <key>`. There is no other way to get a key into the
app: no text picker, keyboard, menu or other entry path on the watch.

**Why the phone number + one-time code (OTP) sign-in was dropped.**

- Orion deprecated the code exchange. The official API
  (`api.orionsleep.com/v1`) accepts only user-created API keys.
- Typing a ~50-character key on a five-button watch is unusable, so on-device
  entry is gone too; the settings field in the Garmin Connect app is the
  only input.
- A key never refreshes: an expired, revoked or unknown key gets
  `401 {"error":{"code":"unauthorized"}}`. That removes the whole token
  refresh path (refresh token, expiry margin, refresh before each call).

**Key format.** `AuthState.normalizeKey()` trims spaces, tabs, CR and LF;
`AuthState.isWellFormedKey()` requires a non-empty value starting with `os_`
(case-sensitive). A value that is not well-formed is never sent over the
network; the screen says "That's not an Orion API key" instead. A
well-formed key is checked with `GET /v1/devices` (the API has no
"who am I" call); on 2xx it is stored as the validated key and the fetched
devices go straight to the device list, so the list does not fetch again.

**Where auth state lives.**

| Data | Where | Notes |
|---|---|---|
| API key as typed by the user | `Application.Properties` `api_key` (`resources/settings/`) | Set only in the Garmin Connect app; device code reads it and never writes it. A `password` field, `maxLength` 128 (Orion's docs do not state a key length). |
| Validated key | `Application.Storage` `orion_access_token` | Written after `GET /v1/devices` accepts the key. The same Storage name older builds used, so a 0.0.2 user with an `os_` key keeps working with no rewrite. |
| Upgrade notice | `Application.Storage` `orion_upgrade_notice` (`true`) | Set by the launch migration; removed when a key validates. |
| Legacy: `orion_auth_method`, `orion_refresh_token`, `orion_expires_at` | Deleted on launch | Read only by the classifier and deleted by the migration. New code never writes them. |

**Launch migration** (`AuthState.migrateOnLaunch()`, first thing in
`OrionSleepApp.getInitialView()`, never in the glance). A pure classifier,
`AuthState.classify(method, accessToken, refreshToken, expiresAt)`, sorts
stored state into:

- `clean`: nothing stored (an upgrade notice alone is still `clean`);
- `current`: a stored key starting with `os_` and no legacy state (a
  leftover method `api_key` next to it is fine);
- `legacy`: method `otp`, any refresh token or expiry value, or a stored key
  that does not start with `os_`.

`legacy` deletes all stored auth state and sets the upgrade notice; `clean`
and `current` change nothing. The notice keeps the provisioning screen on
its **upgrade** variant (instead of **first-run**) across launches until a
key validates.

**Routing.** A validated key that still equals the trimmed `api_key`
setting goes straight to the device list. Anything else opens the
provisioning screen, which checks the setting at once.

**Settings changes.** `OrionSleepApp.onSettingsChanged()` hands the change
to the visible provisioning screen (it registers itself with the app), so a
newly pasted key is picked up without pressing anything. While the list or
control view is open, `AuthState.settingsChangeAction()` decides: the same
key (for example only `primary_side` changed) does nothing; an empty setting
clears the stored key and shows first-run (this is how a user signs out);
any other value opens the provisioning screen to check or explain it.

**Key rejected.** A 401 from any call made with the stored key (device
list, per-row state, control read or write) clears the stored key and shows
the provisioning screen in its **key-rejected** state ("Your API key expired
or was revoked…"), never the generic error screen. There is no on-device
sign-out: the key would come straight back from the setting. To sign out,
clear the key in the Garmin Connect app and delete it at
`docs.orionsleep.com/api-keys`.

**Glance.** `AuthState.hasUsableStoredKey()` (Storage only, no network,
`Toybox.Lang` + `Toybox.Application` only) is true only for a `current`
store, so a 0.0.2 user who has not opened the app since updating sees
"Sign in required".

## Primary side setting

A bed has two zones, A and B, and each sleeper usually only cares about their
own. The `primary_side` setting picks the zone the control view opens on.

- **Where it lives**: `Application.Properties` as `primary_side`
  (`resources/settings/properties.xml`). `0` = side A (`zone_a`), `1` = side B
  (`zone_b`); the default is `0`. Any other value counts as A.
- **Who writes it**: the user, in the app's settings in Garmin Connect. The
  app never writes it (it is a property, not `Application.Storage`).
- **Who reads it**: only `DeviceModel.primaryZoneId()`. No other file reads
  the property key. `DeviceModel.primaryZoneIndex()` maps the id to an index
  in the bed's zone list and falls back to the first zone when the primary
  zone is missing (a single-zone bed, unknown zone ids).
- **When it applies**: the control view focuses the primary zone once per
  open, on its first successful load. After that a refresh or a temperature
  change keeps whatever zone the user switched to, and a changed setting takes
  effect on the next open.
- **Reuse**: the helper uses only `Lang` and `Application`, so the glance
  feature (oga-6bf) can call the same helper to show the primary side.

## No Background Service

API keys do not expire on a schedule and need no refresh, so there is
nothing to keep fresh in the background. Every screen makes a live call
when it opens. **Decision: no Background Service** (no extra permission, no
second execution context, no battery cost). The glance temperature work
(oga-6bf) may revisit this; `AuthState` and `OrionApi` use only
`Toybox.Lang` and `Toybox.Application`, so a background service could link
them.

## Official API endpoints and error policy

Base `https://api.orionsleep.com` (one constant, `OrionApi.BASE_URL`),
paths under `/v1`, JSON, temperatures in °C. Devices are addressed by the
`id` from the device list, **never** by `serial_number` (display only).
Unknown fields are ignored.

| Call | Endpoint | Used by |
|---|---|---|
| List devices (also validates a key) | `GET /v1/devices` → `{"devices":[…], "shared_with":[…]}` | provisioning check, device list |
| Device state | `GET /v1/devices/{device_id}` → `zones[] {id, temp, on}` (plus `status`, `water_fill`, ignored for now) | device list row glyphs, control view |
| Set zones | `PUT /v1/devices/{device_id}/zones` with `{"zones":[{"id", "temp"?, "on"?}]}` → `{"success", "zones":[…]}` | control view |

Power stays the per-zone `on` flag; there is no whole-device power call.
The control view still sends one zone per request after the ~1 s quiet
period (oga-23f) and parses the reply's zones exactly like a state read.

**Errors.** The API answers `{"error":{"code","message"}}`. The pure
`OrionApi.classifyError(status, body)` returns a kind and prefers a known
`error.code` over the status; it never reads `error.message`:
`unauthorized` (401), `forbidden` (403), `rate_limited` (429), `unavailable`
(503), `invalid` (400), `not_found` (404), `conflict` (409), `internal` (500
and other 5xx), `network` (negative Connect IQ codes such as `-104` no
connection, `-300` timeout), `bad_response` (a 2xx without a usable body, or
Connect IQ `-400`…`-403`: a response arrived but could not be processed) and
`other`. Views get an `OrionError` (kind + message) and never see a status
or a body.

| Kind | What the user sees |
|---|---|
| `unauthorized` | the key-rejected screen |
| `forbidden` | "Your Orion account isn't allowed to do that on this bed." |
| `rate_limited` | "Too many requests to Orion. Wait a minute and try again." (or "Wait N s" when known) |
| `unavailable` | "Orion's service is unavailable. Try again later." |
| `network` | "No connection. Check Bluetooth and the Garmin Connect app." |
| anything else | "Something went wrong (HTTP <code>). Try again." |

**Rate limit and retries.** Orion allows 120 requests per minute per
account, shared by all its keys. A 429 is retried automatically by
`OrionClient`, at most **3 tries in total** for one logical call. Connect IQ
does not expose response headers, so `Retry-After` cannot be read on the
device, and the documented 429 body has no wait field; the client waits
2 s, then 4 s (or a body `retry_after` if Orion ever adds one, giving up at
once when that asks for more than 10 s). The decision is the pure
`OrionApi.retryDelayMs()`. The retry `Timer` exists only while a retry is
scheduled (the control view already owns one timer). Nothing else is
retried automatically: a 503 is shown and the user retries.

**Cancelling.** An in-flight request cannot be aborted on Connect IQ. Each
call carries a generation number as `:context`; a new call or `cancel()`
bumps it and the stale reply is dropped. Views cancel in `onHide()`; the
control view first hands any waiting temperature batch to the network.

## Backend seam (for oga-2cx)

Views reach the API only through `OrionBackend` (`setKey`, `listDevices`,
`getDeviceState(deviceId)`, `setZones(deviceId, zones)`, `cancel`), whose
callbacks are `(result, OrionError or Null)`. Results are normalised shapes:
the device list is an array of device dictionaries (`id`, `name`, `zones`,
`temperature_range`), state and the zones reply are a dictionary with
`zones[] {id, temp, on}`. A second backend (Ember & Tide, oga-2cx) can
implement the same surface; no backend-selection setting exists yet.

### Explicitly deferred (not MVP, filed as lower-priority follow-ups)

- **Away mode** (`POST /v1/sleep-configurations/user-away`) — presence
  override that also powers the mattress down.
- **Sleep schedule / temperature-offset sliders**
  (`PUT /v1/sleep-schedules`) — the HA integration's app-style -10…+10
  offset sliders, mapped through the device's non-linear
  `temperature_scale.relative` lookup table.
- **Sleep insights** (`GET /v2/insights`, `GET /v3/insights`) — read-only
  sleep score / HRV / trend display.

None of these are needed for "control the bed from your wrist/handlebars";
they're genuinely separable features the bead flagged as "worth exposing"
during design, not core control.

## Screens

1. **Provisioning** (`ProvisioningView.mc`) — one screen, nothing to type.
   States: first-run, upgrade, not-a-key, checking, key-rejected, error
   (see "Auth: API key only"). It re-reads the setting on first show, on a
   settings change and on SELECT / ENTER / START / LAP / tap; BACK exits.
   Text is word-wrapped to the screen (the chord on round screens), with
   shorter copy and no title on small screens.
2. **Device list** (`DeviceListView.mc`) — one row per bed (name, model,
   on/off glyph from a per-row state read), `GET /v1/devices`. A single
   device opens its control view directly. MENU, START and LAP refresh;
   there is no menu and no sign-out.
3. **Device control** (`DeviceControlView.mc`) — per zone: power toggle and
   temperature (UP/DOWN or swipe), zone switch by swipe; opens on the
   primary side. On the full-screen error, SELECT / ENTER / tap retry the
   read (oga-8eg, oga-x91); otherwise they toggle power.

## Store publication

Same shape as GarminMerge's `docs/STORE_PUBLICATION.md` + `PRIVACY.md`:
`Communications` is the only permission needed (`makeWebRequest` to
`api.orionsleep.com`); a privacy policy is required because the app handles
an account credential (the Orion API key) and bed state. See [docs/STORE_PUBLICATION.md](STORE_PUBLICATION.md) (pre-flight
checklist + drafted listing copy) and [PRIVACY.md](../PRIVACY.md) (privacy
policy), drafted in oga-qiv now that the control UI (oga-8m6) is real.
Screenshots still block on multi-device-family verification (oga-p8a).

## Implementation beads filed from this design

See the bead list recorded on oga-fsf's notes/design fields and the beads
themselves (`oga-` prefix) for the concrete, decomposed follow-up work:
REST client module, on-device key storage, provisioning UI,
device list + control UI, multi-device-family testing, store-publication
prep, and the three explicitly-deferred stretch features (away mode,
schedule offsets, insights display).
