extends SceneTree


func _init():
	var s = load("res://core/campaign.gd")
	print("campaign loaded: ", s != null)
	quit()
