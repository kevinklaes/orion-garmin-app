# orion-garmin-app

Connect IQ **Device App** (not a widget, not a data field) to control an
[Orion Sleep](https://www.orionsleep.com/) smart mattress topper — turn it
on/off and set zone temperature — from a Garmin watch or Edge bike computer.

## Status

Core app complete: provisioning (API key or phone+OTP), device list, and
device control (power/temperature) all implemented and verified across
both watch and Edge device families. Remaining work is 3 optional stretch
features (away-mode toggle, sleep insights display, schedule temperature
-offset sliders — see `bd list`) and store submission
([docs/STORE_PUBLICATION.md](docs/STORE_PUBLICATION.md)).

- `manifest.xml` / `monkey.jungle` — Device App (`type="watch-app"`) targeting
  both watch (`fenix7`, `venu3`) and Edge (`edge840`, `edge1040`) product
  families.
- `source/OrionSleepApp.mc` — app entry point, routes to provisioning or
  device list based on `OrionAuth.hasStoredToken()`.
- `source/ProvisioningView.mc`, `source/DeviceListView.mc`,
  `source/DeviceControlView.mc` — the three real screens.
- `source/OrionClient.mc` — REST client against the live Orion Sleep API.
- `source/OrionAuth.mc` — on-device token storage + refresh.
- `resources/settings/` — `api_key` and `phone` fields (phone-side settings
  convenience; the actual OTP verification code is always entered on-device,
  never stored as a static property), plus `primary_side`, the side of the
  bed (A or B) the app opens on.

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
manifest.xml           # Device App, watch + Edge products, Communications permission
monkey.jungle
source/
  OrionSleepApp.mc      # App entry, getInitialView (placeholder StatusView for now)
  StatusView.mc         # Placeholder screen — real screens are follow-up beads
resources/
  strings/ strings.xml
  drawables/            # Placeholder launcher icon — replace before store submission
  settings/ properties.xml + settings.xml   # api_key / phone convenience fields
docs/
  DESIGN.md             # Full design doc from oga-fsf
```
