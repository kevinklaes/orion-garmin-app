# Testing the app yourself

A unit-test suite (`source/AuthStateTest.mc`, `source/OrionApiTest.mc`,
`source/PrimarySideTest.mc`, `source/DeviceControlViewTest.mc`) covers key
format, the stored-state classifier and migration, error kinds, the 429
retry decision, messages, device-id paths, response parsing, the primary
side logic and SELECT-to-retry on the control view's error screen (see
[Unit tests](#unit-tests)). Everything else is still
verified manually, via the Connect IQ simulator or a real device (Connect IQ
apps aren't easily unit-testable the way a typical backend service is). The
README's "Build" section only shows a raw `monkeyc` compile command, not how
to actually run and click through the app; this doc covers that.

## What you need

- **Connect IQ SDK** + a developer key (`.der` file) — same ones used for
  building (see [README.md](../README.md#build)).
- **An Orion API key** for the end-to-end parts. Create one at
  `docs.orionsleep.com/api-keys`. The key is set **only** in the app's
  settings: in the Garmin Connect app on a real device, or in the
  simulator's app-settings editor (File → Edit Persistent Storage → Edit
  Application.Properties data, field `api_key`). There is no way to type a
  key on the watch. The app talks to the real production API at
  `https://api.orionsleep.com`; there's no mock/sandbox mode. Without a
  real key you can still exercise every provisioning state and the error
  paths, but not the device list or control screens, which need a real
  Orion account with a bed. Never paste a real key into a log, bead or
  commit.

## Running it in the simulator

Easiest path — VS Code with the Monkey C extension:

1. Open this repo in VS Code.
2. Command palette → **Monkey C: Run** (or the play button in the status
   bar). Pick a target device when prompted — `fenix7` and `venu3` are the
   two watches, `edge840`/`edge1040` are the two Edge bike computers (all
   four are declared in `manifest.xml`).
3. This launches the Connect IQ simulator with the app installed and
   running. The simulator boots to whatever `OrionSleepApp.getInitialView()`
   resolves to — the provisioning screen unless a validated key is stored
   and still equals the `api_key` setting, otherwise straight to the device
   list.

Command-line alternative (what's actually being used under the hood, and
what CI-less verification passes have used so far — see oga-p8a):

```bash
monkeyc -f monkey.jungle -d fenix7 -o bin/OrionSleep.prg -y /path/to/developer_key.der
monkeydo bin/OrionSleep.prg fenix7
```

**Simulator gotcha**: `monkeydo` talks to a single shared simulator
instance on a fixed port (5-6 digit default around 1234), same as any
other Connect IQ project you might have building at the same time — if
you get a stale/blank simulator window or it doesn't seem to pick up a
fresh build, check whether another `monkeydo`/simulator process is already
running and holding that instance, and kill it before retrying.

## Unit tests

The tests are Connect IQ `(:test)` functions, built into a separate test
binary and run in the simulator:

```bash
SDK="$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")bin"
"$SDK/monkeyc" -f monkey.jungle -d fenix7 -o bin/OrionSleep-test.prg -y /path/to/developer_key.der -w --unit-test
pgrep -f "ConnectIQ.app/Contents/MacOS/simulator" || "$SDK/connectiq" &
# wait about 10 seconds for the simulator to start
perl -e 'alarm 150; exec @ARGV' "$SDK/monkeydo" bin/OrionSleep-test.prg fenix7 -t
```

A passing run ends with `PASSED (passed=26, failed=0, errors=0)`. **Read the
result from that last output line, not from the exit code**: `monkeydo -t`
has been seen to exit 1 for passing and failing runs alike. The `perl alarm`
wrapper stops a hung run after 150 seconds.

The tests never write a property, so the side they expect comes from
whatever `primary_side` the simulator currently has; they pass with either
value. `AuthStateTest.migrationClearsLegacyAndSetsMarker` writes the auth
Storage keys and puts back whatever it found before it returns. Test keys
are fake (`os_test_…`).

## What to actually click through

1. **Provisioning** (`ProvisioningView.mc`) — one screen, nothing to type.
   Set `api_key` in the app-settings editor; the screen re-checks on its
   own when the setting changes (and on SELECT / tap). The console shows
   `OrionClient: GET /v1/devices (try 1)` for every check that goes to the
   network.
   - *First run*: fresh simulator profile, `api_key` empty → "Create an API
     key at docs.orionsleep.com/api-keys, then paste it…".
   - *Not a key*: `api_key` = `abc` → "That's not an Orion API key. Keys
     start with os_…", and **no** `OrionClient: GET` line in the console.
   - *Upgrade*: seed the Storage a 0.0.2 build left behind (File → Edit
     Persistent Storage → Edit Application.Storage data):
     `orion_auth_method` = `otp`, `orion_refresh_token` = any string. Leave
     `api_key` empty and relaunch → console shows `AuthState: cleared legacy
     sign-in state, upgrade notice set`, the screen says "Orion Sleep now
     uses Orion's official API and needs an API key…", and only
     `orion_upgrade_notice` is left in Storage. Relaunch again: still the
     upgrade screen until a key validates.
   - *Key rejected*: `api_key` = `os_test_fake` → "Checking key…", then
     `GET /v1/devices response 401` and "Your API key expired or was
     revoked…". With a real key, revoke it at
     `docs.orionsleep.com/api-keys` while the list is open and refresh: the
     same screen, not a generic error.
   - *Signed in*: a real key → "Checking key…", then the device list (or
     the control view for a single bed). Clearing `api_key` while the list
     is open goes back to first-run and the glance says "Sign in required".
2. **Device list** (`DeviceListView.mc`, oga-8m6) — GET `/v1/devices`. If
   your account has exactly one paired device it may auto-select and skip
   straight to control.
3. **Device control** (`DeviceControlView.mc`, oga-8m6) — per-zone power
   toggle + temperature adjust. Reads `GET /v1/devices/{device_id}` and
   writes `PUT /v1/devices/{device_id}/zones`, keyed on the device's `id`
   from the device list (never its serial number). On the full-screen
   error (turn the simulator's connection off, then open a bed), SELECT or
   a tap retries the read instead of doing nothing (oga-8eg, oga-x91).
4. **Multi-device-family check** (oga-p8a, already verified once) — if you
   want to re-check yourself, repeat the above on both a watch target
   (`fenix7` or `venu3`, round screen, 5-button input) and an Edge target
   (`edge840`/`edge1040`, tall rectangular screen, button-only input, no
   touch) to confirm nothing clips or assumes touch input.
5. **Primary side** (`primary_side` setting) — change the setting in the
   simulator's App Settings Editor for the running app (on a real watch,
   in the app's settings in Garmin Connect). Needs a bed with two zones.
   - Set it to `1`, then open the bed: expect "Zone B" with the second page
     dot lit, both from the device list and from the single-device
     auto-select.
   - Still on `1`, switch to Zone A, refresh with START, then change the
     temperature: the focus stays on Zone A.
   - Set it back to `0` (or clear it): expect "Zone A" on the next open.
   - Change the setting while on the device list, then open the bed: it
     opens on the new side.

## Temperature batching (oga-23f)

On the control screen a temperature press only changes the number on
screen. One PUT with the final temperature goes out about a second
(`QUIET_PERIOD_MS`, 1000 ms) after the last press. Switching zone, a power
tap, Back and leaving the view send straight away. Only one request is on
the wire at a time; "Updating…" shows only while one is.

**Counting sends.** Every update prints
`OrionClient: PUT /v1/devices/{id}/zones (try 1)` and every reply prints
`OrionClient: PUT /v1/devices/{id}/zones response <code>` in the simulator
console. A 429 prints `OrionClient: 429, retrying in <ms> ms` and a
`(try 2)` line; at most three tries are sent. Each
request line should be followed by its response line before the next
request line. To make sends fail, turn the simulator's connection off in
its Settings menu. The app talks to the production API, so keep changes to
a degree or two.

1. **Five quick UP presses.** The number steps 0.5° on every press. Exactly
   one PUT line, printed about a second (0.8–1.5 s) after the last press.
   The status line is empty until that PUT starts.
2. **Failed send.** Connection off, five UP presses. After the send fails
   the zone shows the value from before the first press (not one step
   below the last) and a red `Error: …`. The next UP press clears the
   error at once.
3. **Zone switch** (two-zone device). Three UP presses on zone A, then
   swipe to zone B at once. B appears at once and the PUT line prints at
   the swipe, not a second later. With the connection off, swiping back
   shows A at its old value; B is unchanged.
4. **Leave at once.** Three UP presses, then Back at once. With the view
   pushed from the device list, the PUT line prints as the view hides and
   nothing fires later. On a single-device account (control view is the
   root, Back exits the app) note whether the PUT line prints and whether
   a response line follows before exit.
5. **Temperature then power.** UP twice, then SELECT within a second. One
   PUT carrying both the new temperature and the toggled power. Refresh or
   reopen: the bed has both. SELECT with nothing waiting sends one PUT at
   once, as before.
6. **Press during "Updating…".** While a PUT is in flight, press UP again.
   The number changes at once, survives the reply, and one more PUT
   follows the first response line.

START/LAP (refresh) is ignored while a temperature change is waiting or a
request is in flight; press it again after the send finishes.

## Known gaps (not bugs, just not built yet)

The 3 remaining P3 stretch beads (away-mode toggle, read-only sleep
insights, schedule temperature-offset sliders) aren't implemented — the
app only does power on/off + direct temperature control today.
