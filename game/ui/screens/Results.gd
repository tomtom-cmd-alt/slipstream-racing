extends MenuScreen
## Results of the last race: classification table, the player's lap times, objectives
## with stars earned, credits reward; continue to standings (campaign) or back.


func _on_ready() -> void:
	var results: Array = (
		App.last_results.get("results", App.last_results) if App.last_results is Dictionary else []
	)
	var cfg: Dictionary = App.race_config
	var event: Dictionary = cfg.get("event", {})
	set_title("RESULTS")
	back_target = "res://ui/screens/MainMenu.tscn"
	_back_button.visible = false
	var pr: Dictionary = {}
	for r in results:
		if r.get("is_player", false):
			pr = r
	var table := RichTextLabel.new()
	table.bbcode_enabled = true
	table.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table.add_theme_font_size_override("normal_font_size", 20)
	var lines := "[b]POS  DRIVER                 CAR                          BEST LAP      TIME[/b]\n"
	for r in results:
		var marker := "[color=#ffd34d]" if r.get("is_player", false) else "[color=#d8dde5]"
		var elim := "  (eliminated)" if r.get("eliminated", false) else ""
		lines += (
			"%s%-4s %-22s %-28s %-13s %s%s[/color]\n"
			% [
				marker,
				str(r.get("position", 0)),
				String(r.get("driver", "")).left(22),
				String(r.get("car_id", "")).left(28),
				App.format_time(float(r.get("best_lap", 0.0))),
				App.format_time(float(r.get("total_time", 0.0))),
				elim
			]
		)
	table.text = lines
	content.add_child(table)
	if not pr.is_empty():
		var head := Label.new()
		head.theme_type_variation = "TitleLabel"
		head.add_theme_font_size_override("font_size", 48)
		head.text = (
			"%s  —  P%d of %d"
			% [_ordinal(int(pr.get("position", 0))), int(pr.get("position", 0)), results.size()]
		)
		if pr.get("fastest_lap", false):
			head.text += "   FASTEST LAP"
		content.add_child(head)
		if event.has("objectives"):
			var stars := int(pr.get("stars", 0))
			var met: Array = pr.get("objectives_met", [])
			var objs := Label.new()
			objs.theme_type_variation = "H2Label"
			var txt := "%s  (%d / 3 ★)\n" % ["★".repeat(stars) + "☆".repeat(3 - stars), stars]
			var i := 0
			for o in event.get("objectives", []):
				txt += (
					"%s  %s\n"
					% ["✔" if i < met.size() and met[i] else "✘", String(o.get("text", ""))]
				)
				i += 1
			objs.text = txt
			content.add_child(objs)
		var reward := Label.new()
		reward.theme_type_variation = "BodyLabel"
		reward.text = (
			"Credits earned: %d   (balance %d)"
			% [
				(
					Campaign.reward_credits(event, int(pr.get("stars", 0)))
					if not event.is_empty()
					else 0
				),
				int(SaveSystem.profile["credits"])
			]
		)
		content.add_child(reward)
	add_button("CONTINUE", _continue).grab_focus()


func _continue() -> void:
	AudioDirector.play_ui("click")
	if not App.race_config.get("event", {}).is_empty():
		App.set_meta(
			"current_championship",
			String(
				Campaign.championship_of_event(String(App.race_config["event"].get("id", ""))).get(
					"id", ""
				)
			)
		)
		App.go_to("res://ui/screens/Standings.tscn")
	else:
		App.go_to(String(App.race_config.get("return_to", "res://ui/screens/MainMenu.tscn")))


func _ordinal(n: int) -> String:
	match n % 10:
		1:
			return "%dst" % n if n % 100 != 11 else "%dth" % n
		2:
			return "%dnd" % n if n % 100 != 12 else "%dth" % n
		3:
			return "%drd" % n if n % 100 != 13 else "%dth" % n
		_:
			return "%dth" % n
