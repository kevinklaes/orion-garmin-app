# orion-garmin-app

Connect IQ **Device App** (not a widget, not a data field) to control an
[Orion Sleep](https://www.orionsleep.com/) smart mattress topper — turn it
on/off and set zone temperature — from a Garmin watch or Edge bike computer.

## Status

Core app complete: sign-in with an Orion API key, device list, and device
control (power/temperature) on Orion's official API
(`api.orionsleep.com`, since 0.2.0), verified across both watch and Edge
device families. Remaining work is 3 optional stretch features (away-mode
toggle, sleep insights display, schedule temperature-offset sliders — see
`bd list`) and store submission
([docs/STORE_PUBLICATION.md](docs/STORE_PUBLICATION.md)).

**Signing in.** Create an API key at `docs.orionsleep.com/api-keys`, then
paste it into Orion Sleep's settings **in the Garmin Connect app**. That is
the only place to set the key: the watch has no way to type one. Keys start
with `os_`. To sign out, clear the key there and delete it at
`docs.orionsleep.com/api-keys`.

- `manifest.xml` / `monkey.jungle` — Device App (`type="watch-app"`) for
  watch and Edge products.
- `source/OrionSleepApp.mc` — app entry: runs the stored-auth migration,
  routes to provisioning or the device list, handles settings changes.
- `source/ProvisioningView.mc`, `source/DeviceListView.mc`,
  `source/DeviceControlView.mc` — the three screens.
- `source/OrionBackend.mc` — the one class the views call (the seam for a
  second backend).
- `source/OrionClient.mc` — HTTP client for the official Orion API.
- `source/OrionApi.mc` — pure API pieces: base URL, device-id paths, error
  kinds, 429 retry decision, messages, parsing.
- `source/AuthState.mc` — key format, stored-state classifier, launch
  migration, Storage accessors.
- `resources/settings/` — `api_key` (set only from the Garmin Connect app)
  and `primary_side`, the side of the bed (A or B) the app opens on.

See [docs/DESIGN.md](docs/DESIGN.md) for the full design and
[docs/TESTING.md](docs/TESTING.md) for how to actually run and click
through the app yourself in the simulator.

## Build

Requires the [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/)
and a developer key.

```bash
monkeyc \
  -f monkey.jungle \
  -d fenix7 \
  -o bin/OrionSleep.prg \
  -y /path/to/developer_key.der
```

Or use the Monkey C VS Code extension: **Build for Device** → pick a target
from `manifest.xml`'s `<iq:products>`.

### CI

`.github/workflows/build.yml` runs on every pull request, every push to `main`
and on manual dispatch, on the runner class in the repo variable
`CI_RUNS_ON_BUILD`. It builds one signed `.iq` for every product in
`manifest.xml` with Connect IQ SDK 9.2.0 and uploads it as the `OrionSleep-iq`
artifact, kept 14 days.

Inputs, by name only:

- secret `CIQ_DEVICES_TOKEN`: read token for `kevinklaes/connectiq-devices`,
  which holds the device definitions;
- secret `GARMIN_DEVELOPER_KEY_BASE64`: the signing key;
- variable `CIQ_SDK_URL` (optional): overrides the SDK download.

Without the key secret, pull request and `main` builds sign with a throwaway
key and the artifact is named `OrionSleep-iq-NOT-PUBLISHABLE`: never upload
that one. CI never uses a Garmin account login. A new product in
`manifest.xml` also needs its definition added to `connectiq-devices`, or CI
fails and lists the missing product.

Lint (`.github/workflows/lint-actions.yml`) runs zizmor and the `actions.lock`
check on the runner class in `CI_RUNS_ON`.

### Releasing

1. On an up-to-date `main`, tag and push:
   `git tag v<x.y.z> && git push origin v<x.y.z>`.
2. When the `build` run for the tag is green, open the Forgejo release
   `v<x.y.z>` and download `OrionSleep-v<x.y.z>.iq`.
3. Upload it at the Garmin developer site (see
   [docs/STORE_PUBLICATION.md](docs/STORE_PUBLICATION.md)).

A tag build fails if the signing-key secret is missing. Re-running it replaces
the release asset.

## Project layout

```
manifest.xml            # Device App, watch + Edge products, Communications permission
monkey.jungle
source/
  OrionSleepApp.mc       # App entry, migration, routing, navigation helpers
  ProvisioningView.mc    # Key from settings only: first-run / upgrade / not-a-key / key-rejected
  DeviceListView.mc      # GET /v1/devices
  DeviceControlView.mc   # GET /v1/devices/{id}, PUT /v1/devices/{id}/zones
  OrionGlanceView.mc     # Glance: "Tap to control" / "Sign in required"
  OrionBackend.mc        # Seam the views use
  OrionClient.mc         # HTTP layer, 429 retry, stale-reply dropping
  OrionApi.mc            # Pure: URL, paths, error kinds, retry, messages, parsing
  AuthState.mc           # Pure + Storage: key format, classifier, migration
  DeviceModel.mc         # Device and zone models, primary side
  AuthStateTest.mc       # (:test) unit tests
  OrionApiTest.mc        # (:test) unit tests
  PrimarySideTest.mc     # (:test) unit tests
  DeviceControlViewTest.mc # (:test) unit tests
resources/
  strings/ strings.xml
  settings/ properties.xml + settings.xml   # api_key, primary_side
docs/
  DESIGN.md             # Design, auth, API and error policy
  TESTING.md            # Simulator and unit-test how-to
  STORE_PUBLICATION.md  # Store checklist and listing copy
```
