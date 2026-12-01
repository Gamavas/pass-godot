@tool
class_name GamavasSignInButton
extends Button
## A "Sign in with Gamavas" button. It starts on press (not release), so on the web the popup
## opens inside the click, as browsers require. Signed in, it shows the player's handle and signs
## them out when pressed. Call GamavasPass.init() before it's used.

## A sign-in finished: the result Dictionary ({ ok, value, error, message }).
signal signed_in(result: Dictionary)

## Ask the player to share their email (they can say no).
@export var ask_for_email := false
## Text while signed out.
@export var sign_in_text := "Sign in with Gamavas"

var _busy := false


func _ready() -> void:
	text = sign_in_text
	if Engine.is_editor_hint():
		return
	action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	pressed.connect(_on_pressed)
	var pass_node = _pass()
	if pass_node != null:
		pass_node.player_changed.connect(_show)
		_show(pass_node.player)


func _pass():
	return get_node_or_null("/root/GamavasPass")


func _show(player) -> void:
	text = sign_in_text if player == null else "@%s · Sign out" % str(player.get("handle", ""))


func _on_pressed() -> void:
	var pass_node = _pass()
	if pass_node == null or _busy:
		return
	_busy = true
	disabled = true
	if pass_node.player != null:
		await pass_node.sign_out()
	else:
		signed_in.emit(await pass_node.sign_in(ask_for_email))
	disabled = false
	_busy = false
