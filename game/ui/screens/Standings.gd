extends MenuScreen
## Championship standings after a race, with links to the next event or the menu.

func _on_ready() -> void:
	var ch_id := String(App.get_meta("current_championship", ""))
	var ch := Campaign.championship(ch_id)
	set_title("STANDINGS — %s" % String(ch.get("name", "")).to_upper())
	back_target = "res://ui/screens/EventList.tscn"
	var table := RichTextLabel.new()
	table.bbcode_enabled = true
	table.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table.add_theme_font_size_override("normal_font_size", 24)
	var rows := Campaign.standings(ch_id)
	var lines := "[b]POS  DRIVER                       POINTS[/b]\n"
	for i in rows.size():
		var r: Dictionary = rows[i]
		var marker := "[color=#ffd34d]" if r.get("is_player", false) else "[color=#d8dde5]"
		lines += "%s%-4s %-28s %d[/color]\n" % [marker, str(i + 1), String(r.get("name", "")).left(28), int(r.get("points", 0))]
	table.text = lines
	content.add_child(table)
	var stars := Label.new()
	stars.theme_type_variation = "H2Label"
	stars.text = "%d / %d ★ in this championship   •   %d ★ total" % [SaveSystem.stars_for_championship(ch_id),
		int(ch.get("events", []).size()) * 3, SaveSystem.stars_total()]
	content.add_child(stars)
	# next unlocked event
	var next_ev := ""
	for ev in ch.get("events", []):
		if SaveSystem.event_result(String(ev.get("id", ""))).is_empty() and Campaign.is_event_unlocked(String(ev.get("id", ""))):
			next_ev = String(ev.get("id", ""))
			break
	if next_ev != "":
		add_button("NEXT EVENT", func():
			AudioDirector.play_ui("click")
			App.set_meta("current_event", next_ev)
			App.go_to("res://ui/screens/EventBriefing.tscn")).grab_focus()
	else:
		var chs := Campaign.championships()
		var idx := int(ch.get("index", 0))
		if idx + 1 < chs.size() and Campaign.is_championship_unlocked(chs[idx + 1]):
			add_button("NEXT CHAMPIONSHIP", func():
				AudioDirector.play_ui("click")
				App.set_meta("current_championship", String(chs[idx + 1].get("id", "")))
				App.go_to("res://ui/screens/EventList.tscn")).grab_focus()
		else:
			add_button("EVENT LIST", func():
				App.go_to("res://ui/screens/EventList.tscn")).grab_focus()
	add_button("MAIN MENU", func(): App.quit_to_menu())
	AudioDirector.play_music("music_results")
