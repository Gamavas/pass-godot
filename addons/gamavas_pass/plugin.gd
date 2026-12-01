@tool
extends EditorPlugin
## Adds the GamavasPass autoload while the plugin is enabled.

const AUTOLOAD := "GamavasPass"


func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD, get_script().resource_path.get_base_dir() + "/gamavas_pass.gd")


func _disable_plugin() -> void:
	remove_autoload_singleton(AUTOLOAD)
