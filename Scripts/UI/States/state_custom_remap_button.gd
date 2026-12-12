extends HBoxContainer

## One direction row of the state panel: label + shared RemapButton + remove.

@export var key_type : String = ""

const LABEL_KEYS := {
	"key_up": "TR_KEY_UP",
	"key_down": "TR_KEY_DOWN",
	"key_left": "TR_KEY_LEFT",
	"key_right": "TR_KEY_RIGHT",
}


func _ready() -> void:
	# Bare keys are translated at draw time, so a language switch needs no refresh.
	%State.text = LABEL_KEYS.get(key_type, key_type)
	# The child's _ready ran before this export was set; re-label it for this slot.
	var remap_button : RemapButton = %StateRemapButton
	remap_button.key_type = key_type
	remap_button.update_key_text()


## Re-reads the selected state's binding for this slot.
func refresh() -> void:
	%StateRemapButton.update_key_text()
