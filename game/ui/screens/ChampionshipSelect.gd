extends MenuScreen
## Championship select: one card per championship with stars, lock state and description.

var _cards: Array[Button] = []


func _on_ready() -> void:
	set_title("CAMPAIGN")
	back_target = "res://ui/screens/MainMenu.tscn"
	var total := SaveSystem.stars_total()
	var header := Label.new()
	header.text = "%d ★ total   •   %d cr" % [total, SaveSystem.profile["credits"]]
	header.theme_type_variation = "H2Label"
	content.add_child(header)
	var chs := Campaign.championships()
	if chs.is_empty():
		var l := Label.new()
		l.text = "Campaign data missing (game/data/campaign.json)."
		content.add_child(l)
		return
	for ch in chs:
		var unlocked := Campaign.is_championship_unlocked(ch)
		var stars := SaveSystem.stars_for_championship(String(ch.get("id", "")))
		var b := add_button("", _open.bind(String(ch.get("id", ""))))
		b.text = (
			"%s   %s\n%s\n%d / %d ★"
			% [
				"" if unlocked else "[LOCKED]  ",
				String(ch.get("name", "")),
				String(ch.get("description", "")),
				stars,
				int(ch.get("events", []).size()) * 3
			]
		)
		if not unlocked:
			var prev: Dictionary = Campaign.championships()[int(ch.get("index", 1)) - 1]
			b.text += (
				"   — earn %d ★ in %s"
				% [int(prev.get("unlock_next_stars", 10)), prev.get("name", "")]
			)
			b.disabled = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(0, 92)
		_cards.append(b)
	AudioDirector.play_music("music_menu_01")


func _open(ch_id: String) -> void:
	AudioDirector.play_ui("click")
	App.set_meta("current_championship", ch_id)
	App.go_to("res://ui/screens/EventList.tscn")
