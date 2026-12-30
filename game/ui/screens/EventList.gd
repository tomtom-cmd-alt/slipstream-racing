extends MenuScreen
## Event list for the selected championship: 8 rounds with stars and unlock state.

var ch_id := ""


func _on_ready() -> void:
	ch_id = String(App.get_meta("current_championship", ""))
	var ch := Campaign.championship(ch_id)
	set_title(String(ch.get("name", "CHAMPIONSHIP")).to_upper())
	back_target = "res://ui/screens/ChampionshipSelect.tscn"
	var standings := Campaign.standings(ch_id)
	var pos := 0
	for i in standings.size():
		if standings[i].get("is_player", false):
			pos = i + 1
	var header := Label.new()
	header.theme_type_variation = "H2Label"
	header.text = (
		"%d ★   •   %d pts   •   P%d in standings"
		% [
			SaveSystem.stars_for_championship(ch_id),
			int(SaveSystem.profile["championship_points"].get(ch_id, 0)),
			pos
		]
	)
	content.add_child(header)
	for ev in ch.get("events", []):
		var eid := String(ev.get("id", ""))
		var unlocked := Campaign.is_event_unlocked(eid)
		var res := SaveSystem.event_result(eid)
		var fmt := String(ev.get("format", "circuit"))
		if bool(ev.get("reverse_grid", false)):
			fmt = "reverse grid"
		var track_name := String(
			AssetDB.track(String(ev.get("track", ""))).get("name", ev.get("track", ""))
		)
		var ev_name := String(ev.get("name", "")).replace(
			"Round %d — " % int(ev.get("round", 0)), ""
		)
		var text := (
			"R%d  %s\n     %s  •  %s  •  %s"
			% [
				int(ev.get("round", 0)),
				ev_name,
				track_name,
				fmt,
				String(ev.get("weather", "")).to_upper()
			]
		)
		if res.is_empty():
			text += "\n     not raced yet"
		else:
			text += (
				"\n     %d ★   best P%d   best lap %s"
				% [
					int(res.get("stars", 0)),
					int(res.get("best_position", 99)),
					App.format_time(float(res.get("best_lap", 0.0)))
				]
			)
		var b := add_button(text, _open.bind(eid))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(0, 84)
		b.disabled = not unlocked
		if not unlocked:
			b.text = "[LOCKED]  " + b.text + "\n     earn a star in the previous round"
	AudioDirector.play_music("music_menu_02")


func _open(event_id: String) -> void:
	AudioDirector.play_ui("click")
	App.set_meta("current_event", event_id)
	App.go_to("res://ui/screens/EventBriefing.tscn")
