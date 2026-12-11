# Changelog

## 0.3.0 (2026-12-06)

- Items sold for Gams: `GamavasPass.items()`, `GamavasPass.owns_item(key)`, `GamavasPass.buy(key, quantity)` (Gamavas's checkout: a popup on the web, the browser on desktop; `cancel_purchase()` stops it waiting) and `GamavasPass.consume(key, quantity)`. Define items on your app's **Items** page in Gamavas Creators.
- The `conflict` error code (not enough of a consumable, or already owned).
- Games are now bought with Gams.

## 0.2.0 (2026-12-01)

- `GamavasPass.access_token()`: the player's access token (refreshed when needed; `signed_out` when no one is) for your own server to verify with `@gamavas/pass-server`.

## 0.1.0 (2026-12-01)

First release.

- Sign in with Gamavas: a popup in web exports (through the Gamavas script), the system browser on Windows, macOS and Linux.
- Achievements and XP: `unlock`, `achievements`, `progress`.
- Paid games: `owns` and `purchase` (card or purchased coins), with test mode.
- `GamavasSignInButton` node.
- Play time for your app's analytics (turn off with `"analytics": false`).
