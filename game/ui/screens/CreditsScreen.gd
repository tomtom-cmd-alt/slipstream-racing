extends MenuScreen
## Credits: the same content as CREDITS.md (game/data/credits.json generated from the
## manifest), scrollable, with clickable source links and the AI disclosure on top.


func _on_ready() -> void:
	set_title("CREDITS")
	back_target = "res://ui/screens/MainMenu.tscn"
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = false
	rt.scroll_active = true
	rt.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rt.add_theme_font_size_override("normal_font_size", 18)
	rt.add_theme_font_size_override("bold_font_size", 24)
	rt.meta_clicked.connect(func(meta): OS.shell_open(String(meta)))
	var c: Dictionary = AssetDB.credits
	var s := (
		"[b]%s[/b]\n\n%s\n\n[i]%s[/i]\n\n"
		% [
			c.get("title", "Slipstream — Credits"),
			c.get("ai_disclosure", ""),
			c.get("track_data", {}).get("text", "")
		]
	)
	if c.has("track_data") and c["track_data"].has("url"):
		s += "[url=%s]openstreetmap.org/copyright[/url]\n\n" % c["track_data"]["url"]
	for author in c.get("authors", []):
		s += "[b]%s[/b]\n" % String(author.get("name", "")).replace("[", "(").replace("]", ")")
		for a in author.get("assets", []):
			s += (
				"• %s — %s ([url=%s]source[/url])\n"
				% [
					String(a.get("name", "")).replace("[", "(").replace("]", ")"),
					a.get("license", ""),
					a.get("source_url", "")
				]
			)
		s += "\n"
	rt.text = s
	content.add_child(rt)
	var hint := Label.new()
	hint.theme_type_variation = "MutedLabel"
	hint.text = "Full licence texts: licenses/ in the repository. Scroll with the stick / mouse wheel."
	content.add_child(hint)
	AudioDirector.play_music("music_credits")
