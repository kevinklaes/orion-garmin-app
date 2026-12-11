# Privacy Policy — Orion Sleep

Orion Sleep is a Connect IQ Device App for Garmin watches and Edge bike
computers that lets you view and control an Orion Sleep smart mattress
topper (power on/off, temperature) paired to your Orion account. This
document describes what data the app handles, and is intended to be hosted
at a public URL and linked from the Connect IQ Store listing (see
[docs/STORE_PUBLICATION.md](docs/STORE_PUBLICATION.md)).

This is a template drafted from the current implementation. Before
publishing, host it at a stable URL and fill in a real owner/contact.

## What data the app handles

| Data | Source | Stored where | Sent to |
|------|--------|---------------|---------|
| Orion API key | You create it at `docs.orionsleep.com/api-keys` and paste it into Orion Sleep's settings in the Garmin Connect app. It cannot be entered on the watch. | The app setting (`Application.Properties`), and on the device in `Application.Storage` once Orion has accepted it | Orion's API (`api.orionsleep.com`), as an `Authorization: Bearer` credential on every request |
| Primary side preference (bed side A or B the app opens on) | You choose it in the app's settings in the Garmin Connect app | `Application.Properties` on-device | Not sent anywhere by this app — it only decides which side of the bed the watch shows first |
| Live bed state (device list, per-zone power/temperature) | Fetched live from Orion's API | Held in memory on-device for display; not persisted | Not sent anywhere further — this is data *received* from Orion for display and control |

The app does not collect or handle a phone number, a one-time sign-in
code, or a refresh token. Builds before 0.2.0 could store sign-in tokens;
0.2.0 deletes them from the device the first time it opens.

No data is sent to the app developer or any third party other than Orion's
own API. There is no analytics, crash reporting, or tracking SDK in this
app. The key is never written to a log.

## Your controls

- **Sign out**: clear the API key in Orion Sleep's settings in the Garmin
  Connect app. The app then removes its stored copy from the device.
- **Revoke access**: delete the key at `docs.orionsleep.com/api-keys`. Orion
  rejects it at once; the app then removes its stored copy and asks for a
  new key.
- **Uninstall**: uninstalling the app from the device (via the Garmin
  Connect app / Connect IQ Store) removes all locally stored settings and
  the stored key.

## GDPR

Per Garmin's Connect IQ SDK guidance, apps that use the `Communications`
permission to handle personal data (here: your Orion account credential and
live bed state) are responsible for their own compliance with applicable
data protection law, including the GDPR. This app minimizes that surface
by:

- Never persisting live bed state — it's fetched live and held only in
  memory.
- Never sending your credential or bed state anywhere except Orion's own
  REST API.
- Handling exactly one credential, the API key you create and can revoke
  at any time at `docs.orionsleep.com/api-keys`.

If you have questions about this policy, contact: `<fill in before
publishing>`.
