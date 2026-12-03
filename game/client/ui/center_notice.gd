extends CenterContainer
## A notice in the middle of the screen: connecting, reconnecting, why the
## server turned this player away, or the run's outcome. Wraps when wider
## than [constant MAX_TEXT_WIDTH]; hidden when empty.

## Widest a notice may grow before wrapping to a second line, in px.
const MAX_TEXT_WIDTH := 280.0

@onready var _text: Label = %Text


func show_text(text: String) -> void:
	visible = text != ""
	_text.text = text
	var width := _text.get_theme_font(&"font").get_string_size(
			text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			_text.get_theme_font_size(&"font_size")).x
	var too_wide := width > MAX_TEXT_WIDTH
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if too_wide else TextServer.AUTOWRAP_OFF
	_text.custom_minimum_size.x = MAX_TEXT_WIDTH if too_wide else 0.0
