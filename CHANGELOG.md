# Changelog

## 0.2.0 (2026-12-01)

- `GamavasPass.access_token()`: the player's access token (refreshed when needed; `signed_out` when no one is) for your own server to verify with `@gamavas/pass-server`.

## 0.1.0 (2026-12-01)

First release.

- Sign in with Gamavas: a popup in web exports (through the Gamavas script), the system browser on Windows, macOS and Linux.
- Achievements and XP: `unlock`, `achievements`, `progress`.
- Paid games: `owns` and `purchase` (card or purchased coins), with test mode.
- `GamavasSignInButton` node.
- Play time for your app's analytics (turn off with `"analytics": false`).
