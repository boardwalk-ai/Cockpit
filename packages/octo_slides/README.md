# OctoSlides (app module)

The AI slide-deck designer in the Octopilot app, under **Create**. The same
designer as OctoSlides on octopilotai.app, on the phone.

| Part | Where |
|---|---|
| Flutter module | `packages/octo_slides` (this package), route `/slides` |
| Backend | `backend-rs/crates/octoslides-api`, port 8797 |
| Shell entry | `apps/cockpit/lib/main_octopilot.dart` (Create, flag `octoslides`) |
| Feature flag | `octoslides`, off by default (`octo-common/src/access.rs` seed); switch it on in the admin app |

## Run it locally

```bash
# backend, dev auth (X-User-Id trusted), no database
cd backend-rs && cargo run -p octoslides-api

# app on the Android emulator (reaches the host as 10.0.2.2:8797)
cd apps/cockpit && flutter run -t lib/main_octopilot.dart --dart-define=OCTOPILOT_DEV_AUTH=true
```

On a phone, point the app at a reachable API:
`--dart-define=OCTOSLIDES_API_URL=http://<host>:8797`.

## Status

Setup: the module is in Create, opens at `/slides`, and checks the API
(`/health`, `/v1/me` with the app's Firebase sign-in). The designer itself
(decks, runs, editing, presenting) comes next.
