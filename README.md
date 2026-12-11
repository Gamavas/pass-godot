# Gamavas Passport for Godot

Sign in with Gamavas for Godot games: player accounts, achievements and XP that carry across games, and selling your game.

- **Web export**: the Gamavas popup, through the Gamavas script in your page.
- **Windows, macOS, Linux** (and the editor): the system browser, then back to the game.
- Android and iOS aren't supported yet.

Godot 4.2 or later. Pure GDScript, no native libraries.

## Install

Copy `addons/gamavas_pass` from this repository into your project's `addons/` folder (or install **Gamavas Passport** from the Asset Library). Then turn it on in **Project → Project Settings → Plugins**. That adds the `GamavasPass` autoload.

## 1. Connect your game

At [creators.gamavas.fun](https://creators.gamavas.fun), connect your game listing. You get a client ID. It's public, so it's fine to put in your game. Under **Where sign-in returns**, add:

- **Web**: the exact page your game runs on, e.g. `https://your-game.example/`.
- **Desktop**: `http://127.0.0.1/` (any port works, as the standard for desktop apps allows).

## 2. Sign players in

```gdscript
extends Node

func _ready() -> void:
    GamavasPass.init("YOUR_CLIENT_ID")
    GamavasPass.player_changed.connect(func(player):
        print("Signed out" if player == null else "Hi @" + player.handle))

func _on_sign_in_pressed() -> void:
    var r = await GamavasPass.sign_in()
    if not r.ok:
        print(r.error, ": ", r.message)   # "cancelled", "timeout", "access_denied" (declined)…
```

Every call returns a Dictionary instead of raising an error:

```gdscript
{ ok = true,  value = <the answer>, error = "",     message = "" }
{ ok = false, value = null,         error = "code", message = "what happened" }
```

`GamavasPass.player` is the signed-in player, remembered between sessions, or `null`:

```gdscript
{ id = "…", handle = "ace", displayName = "Ace", avatarUrl = "https://…", email = null }
```

`id` is the player's Gamavas ID, the same in every game. `email` is only set if you asked for it (`sign_in(true)`) and the player agreed to share it.

Or use the **GamavasSignInButton** node (Add Child Node → GamavasSignInButton). It starts on press, so on the web the popup opens inside the click as browsers require. When the player is signed in, it shows their handle and signs them out on press.

## 3. Achievements and XP

Add achievements to your app in Gamavas Creators, then:

```gdscript
var r = await GamavasPass.unlock("first-win")   # web: shows "Achievement unlocked"
if r.ok and r.value.newlyUnlocked:
    print("+", r.value.xpAwarded, " XP")

var list = await GamavasPass.achievements()     # list.value: [{ key, name, description, iconUrl, xp, unlocked, unlockedAt }]
var me = await GamavasPass.progress()           # me.value: { xp, level, title, toNextLevel }
```

Achievements marked **server** in the portal can only be unlocked from your server, with your secret key.

## 4. Paid games

Set a price on your app's **Store** page in Gamavas Creators, then:

```gdscript
var owned = await GamavasPass.owns()
if owned.ok and not owned.value:
    var bought = await GamavasPass.purchase()   # web: popup (call from a click). Desktop: browser.
    if not (bought.ok and bought.value):
        return                                  # closed, or didn't buy
start_game()
```

Players pay with Gams, and you get 90% of the price. On desktop, `purchase()` checks every few seconds until the game is owned (up to 15 minutes). Call `GamavasPass.cancel_purchase()` if the player goes back.

## 5. Items

Sell items inside your game for Gams: skins, upgrades, potions. Define them on your app's **Items** page in [Gamavas Creators](https://creators.gamavas.fun). Gamavas shows the price and asks the player to confirm, so your game never takes Gams itself. You keep 90%.

```gdscript
var owned = await GamavasPass.owns_item("gold-sword")
if owned.ok and not owned.value:
    var bought = await GamavasPass.buy("gold-sword")   # from a click: a popup on the web
    if bought.ok and bought.value:
        equip("gold-sword")

await GamavasPass.buy("potion", 5)                     # consumables stack
var left = await GamavasPass.consume("potion")         # left.value: how many are left
var items = await GamavasPass.items()                  # items.value: every item, with quantities
```

**Permanent** items are owned once; **consumable** ones stack (up to 99 per purchase) and your game uses them up. In test mode, items are free for you and your testers, in a separate test inventory. See [Selling items](https://docs.gamavas.fun/pass/items).

## Web export: add the script

In your Web export preset, add this to **HTML → Head Include**:

```html
<script src="https://gamavas.fun/sdk/pass.js"></script>
```

The addon loads it itself if it's missing, but when it's in the head, the sign-in popup can close before Godot starts loading in it.

## Desktop

Sign-in opens the player's browser, never a web view inside the game, so players can trust the page and use their saved passwords. Gamavas sends them back to `http://127.0.0.1:<port>/` on their own computer, the game picks up the result, and the browser tab says they can close it. If the player goes back in your game, call `GamavasPass.cancel_sign_in()`. The player is remembered in `user://gamavas_pass.cfg`.

## Options

```gdscript
GamavasPass.init("YOUR_CLIENT_ID", {
    "analytics": true,       # play time for your app's Analytics page; never earns XP
    "test": false,           # test mode: free test purchases for you and your testers; off before you ship
    "loopback_path": "/",    # desktop: the path on http://127.0.0.1/ that sign-in returns to
    "issuer": "https://staging.gamavas.fun/api/auth",  # only for testing against staging
})
```

## Your server

If your game has a server, get the player's access token with `var r = await GamavasPass.access_token()` (`r.value` is the token; `signed_out` when no one is). Send it to your own server, which asks Gamavas who it belongs to with `@gamavas/pass-server`'s `verifyPlayer`. Never trust a player ID your game sends.

## License

MIT. See [LICENSE.md](LICENSE.md).

## Developing this addon

The source lives in the Gamavas monorepo under `sdks/godot`; this repository only gets releases. The tests run headless, without a window or network:

```sh
godot --headless --path sdks/godot --script res://tests/run_tests.gd
```
