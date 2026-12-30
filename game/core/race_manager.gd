class_name RaceManager
extends Node
## Owns one race: countdown, lap/sector timing via spline progress, positions,
## formats (circuit, sprint, time_trial, elimination, endurance, reverse_grid),
## mid-race weather schedule, results and campaign objective evaluation.

signal countdown_step(n: int)  # 3, 2, 1, 0 (= GO)
signal lap_completed(entrant: Entrant, lap_time: float, best: bool)
signal race_finished(results: Array)
signal positions_changed(order: Array)
signal eliminated(entrant: Entrant)
signal race_clock_changed(t: float)
signal player_message(text: String)


class Entrant:
	var car: Car
	var driver: String
	var car_id: String
	var is_player := false
	var player_index := -1
	var device := -1
	var ai: AIInput = null
	var lap := 0
	var spline_idx := 0
	var progress := 0.0
	var passed_half := false
	var lap_start := 0.0
	var best_lap := INF
	var last_lap := 0.0
	var lap_times: Array[float] = []
	var total_time := 0.0
	var finished := false
	var finish_time := 0.0
	var finish_order := 0
	var eliminated := false
	var position := 1
	var collisions := 0
	var offtrack_count := 0
	var laps_led := 0
	var was_offtrack := false
	var grid_slot := 0
	var skill := 0.8

	var track: Track
	var _prev_progress := 0.0

	func progress_metric() -> float:
		return float(lap) * track.length_m + progress


var track: Track
var entrants: Array[Entrant] = []
var config: Dictionary = {}
var state := "countdown"
var race_clock := 0.0
var countdown_t := 0.0
var results: Array = []
var fastest_lap_holder: Entrant = null
var _finish_count := 0
var _elim_timer := 0.0
var _post_finish_timer := 0.0
var _leader: Entrant = null
var _wrong_way_timer := 0.0
var _message_cooldown := 0.0
var _time_up := false
var _grace := 0.0


func setup(p_track: Track, p_config: Dictionary, p_entrants: Array[Entrant]) -> void:
	track = p_track
	config = p_config
	entrants = p_entrants
	countdown_t = 3.5
	for e in entrants:
		e.track = track
		e.car.controls_enabled = false
		e.car.impacted.connect(func(_s, _o): _on_impact(e))
		e.spline_idx = track.nearest_index(e.car.global_position)
		e.progress = track.progress_of(e.car.global_position, e.spline_idx)
		e._prev_progress = e.progress


func laps_target() -> int:
	return int(config.get("laps", track.laps_default))


func time_limit() -> float:
	return float(config.get("time_limit_s", 0.0))


func _physics_process(delta: float) -> void:
	match state:
		"countdown":
			countdown_t -= delta
			var prev := int(ceil(countdown_t - delta))
			var now := int(ceil(countdown_t))
			if now != prev:
				countdown_step.emit(maxi(now, 0))
			if countdown_t <= 0.0:
				state = "racing"
				for e in entrants:
					e.car.controls_enabled = true
					e.lap_start = 0.0
				countdown_step.emit(0)
		"racing":
			race_clock += delta
			race_clock_changed.emit(race_clock)
			_tick_elimination(delta)
			_tick_time_limit(delta)
			for e in entrants:
				_tick_entrant(e)
			_update_positions()
			if _post_finish_timer > 0.0:
				_post_finish_timer -= delta
				if _post_finish_timer <= 0.0:
					_finish_race()
		"finished":
			pass


func _tick_entrant(e: Entrant) -> void:
	if e.finished or e.eliminated:
		return
	var car := e.car
	var idx := track.nearest_index(car.global_position, e.spline_idx)
	var n := track.count
	# wrong-way detection: moving backwards along the spline at speed
	var new_progress := track.progress_of(car.global_position, idx)
	if state == "racing":
		e.total_time = race_clock
	# lap crossing: from the last 10 % of the loop into the first 10 %, having passed the half-way checkpoint
	if (
		e.spline_idx > n * 0.9
		and idx < n * 0.1
		and e.passed_half
		and track.distance_between(e.spline_idx, idx) < n * 0.2 * track.spacing * 1.5
	):
		e.passed_half = false
		e.lap += 1
		var lap_time := race_clock - e.lap_start if state == "racing" else 0.0
		e.lap_start = race_clock
		if lap_time > 1.0:
			e.last_lap = lap_time
			e.lap_times.append(lap_time)
			var best := lap_time < e.best_lap
			if best:
				e.best_lap = lap_time
			if fastest_lap_holder == null or lap_time < fastest_lap_holder.best_lap:
				fastest_lap_holder = e
			lap_completed.emit(e, lap_time, best)
		if _should_finish(e):
			_mark_finished(e)
	elif idx > n * 0.45 and idx < n * 0.55:
		e.passed_half = true
	e.spline_idx = idx
	e.progress = new_progress
	# off-track counting (one event per excursion)
	var off := car.surface == "grass" or car.surface == "sand"
	if off and not e.was_offtrack and absf(car.speed_ms) > 4.0:
		e.offtrack_count += 1
	e.was_offtrack = off
	# wrong way
	var dir := new_progress - e._prev_progress
	if absf(dir) > track.length_m * 0.5:
		dir = 0.0
	if dir < -0.01 and absf(car.speed_ms) > 3.0:
		_wrong_way_timer += get_physics_process_delta_time()
		if e.is_player and _wrong_way_timer > 1.5 and _message_cooldown <= 0.0:
			player_message.emit("WRONG WAY")
			_message_cooldown = 3.0
	else:
		_wrong_way_timer = 0.0
	e._prev_progress = new_progress
	if car.is_flipped() and state == "racing":
		_reset_entrant(e)


func _reset_entrant(e: Entrant) -> void:
	track.reset_car(e.car, e.spline_idx)
	e.passed_half = false
	if e.is_player:
		player_message.emit("RECOVERED")


func _should_finish(e: Entrant) -> bool:
	var fmt := String(config.get("format", "circuit"))
	match fmt:
		"time_trial":
			return false
		"endurance":
			return _time_up
		_:
			return e.lap >= laps_target()


func _tick_time_limit(delta: float) -> void:
	var limit := time_limit()
	if limit <= 0.0 or _time_up:
		if _time_up:
			_grace += delta
			if _grace > 150.0:
				for e in entrants:
					if not e.finished and not e.eliminated:
						e.finished = true
						e.finish_time = race_clock
						e.finish_order = _finish_count + 1
						_finish_count += 1
				_schedule_finish()
		return
	if race_clock >= limit:
		_time_up = true
		player_message.emit("TIME UP — FINISH THIS LAP")
		if String(config.get("format", "")) == "time_trial":
			# time trial: classify by laps + distance immediately
			for e in entrants:
				e.finished = true
				e.finish_time = race_clock
				e.finish_order = _finish_count + 1
				_finish_count += 1
			_schedule_finish()


func _tick_elimination(delta: float) -> void:
	if String(config.get("format", "")) != "elimination":
		return
	var interval := float(config.get("elimination_interval_s", 30.0))
	if interval <= 0.0:
		return
	_elim_timer += delta
	if _elim_timer < interval:
		return
	_elim_timer = 0.0
	var alive: Array[Entrant] = []
	for e in entrants:
		if not e.eliminated and not e.finished:
			alive.append(e)
	if alive.size() <= 1:
		return
	# last by progress
	alive.sort_custom(func(a, b): return a.progress_metric() > b.progress_metric())
	var victim: Entrant = alive[alive.size() - 1]
	victim.eliminated = true
	victim.car.controls_enabled = false
	victim.car.input = null
	victim.position = alive.size()
	eliminated.emit(victim)
	if victim.is_player:
		victim.finished = true
		victim.finish_order = alive.size()
		_schedule_finish(1.0)
	# the remaining driver wins
	if alive.size() - 1 == 1:
		var winner: Entrant = alive[0]
		winner.finished = true
		winner.finish_order = 1
		winner.finish_time = race_clock
		if not victim.is_player:
			_schedule_finish(2.0)


func _on_impact(e: Entrant) -> void:
	e.collisions += 1
	if e.is_player:
		var rig = e.car.get_meta("camera_rig", null)
		if rig != null:
			rig.add_shake(0.35)


func _update_positions() -> void:
	var order := entrants.duplicate()
	order.sort_custom(
		func(a: Entrant, b: Entrant) -> bool:
			if a.finished and b.finished:
				return a.finish_order < b.finish_order
			if a.finished != b.finished:
				return a.finished
			if a.eliminated != b.eliminated:
				return b.eliminated
			return a.progress_metric() > b.progress_metric()
	)
	var i := 1
	for e in order:
		e.position = i
		i += 1
	if _leader == null or (_leader != order[0] and not order[0].is_player and _leader.is_player):
		pass
	if not order.is_empty() and order[0] != _leader:
		_leader = order[0]
	positions_changed.emit(order)


func _mark_finished(e: Entrant) -> void:
	e.finished = true
	e.finish_time = race_clock
	e.total_time = race_clock
	e.finish_order = _finish_count + 1
	_finish_count += 1
	if e.is_player:
		if e.car.effects != null:
			e.car.effects.burst_confetti()
		e.car.auto_drive = true
		var ai := AIInput.new(track, e.car, 0.9)
		e.car.input = ai
		_schedule_finish(4.0)
	else:
		e.car.input = AIInput.new(track, e.car, 0.85)
		# when no player is still racing (or there is no player at all), a finisher can end the race
		if all_players_done():
			_schedule_finish(3.0)


func _schedule_finish(delay: float = 3.0) -> void:
	if _post_finish_timer <= 0.0 or delay < _post_finish_timer:
		_post_finish_timer = delay


func all_players_done() -> bool:
	for e in entrants:
		if e.is_player and not e.finished and not e.eliminated:
			return false
	return true


func _finish_race() -> void:
	if state == "finished":
		return
	state = "finished"
	# classify everyone who is still running by current progress
	var running: Array[Entrant] = []
	for e in entrants:
		if not e.finished and not e.eliminated:
			running.append(e)
	running.sort_custom(func(a, b): return a.progress_metric() > b.progress_metric())
	for e in running:
		e.finished = true
		e.finish_order = _finish_count + 1
		_finish_count += 1
		e.total_time = race_clock
	var order := entrants.duplicate()
	order.sort_custom(
		func(a: Entrant, b: Entrant) -> bool:
			if a.eliminated != b.eliminated:
				return b.eliminated
			return a.finish_order < b.finish_order
	)
	results = []
	for e in order:
		var r := {
			"entrant": e,
			"driver": e.driver,
			"car_id": e.car_id,
			"is_player": e.is_player,
			"player_index": e.player_index,
			"position": e.finish_order,
			"best_lap": e.best_lap if e.best_lap != INF else 0.0,
			"last_lap": e.last_lap,
			"total_time": e.total_time,
			"laps": e.lap,
			"lap_times": e.lap_times,
			"finished": e.finished and not e.eliminated,
			"eliminated": e.eliminated,
			"fastest_lap": e == fastest_lap_holder,
			"collisions": e.collisions,
			"offtrack_count": e.offtrack_count,
			"top_speed_ms": e.car.max_speed_seen,
			"laps_led": e.laps_led,
			"race_time": race_clock,
		}
		if e.is_player:
			var event: Dictionary = config.get("event", {})
			if not event.is_empty():
				r["stars"] = Campaign.stars_for(event, r)
				var met: Array = []
				for obj in event.get("objectives", []):
					met.append(Campaign.objective_met(obj, r))
				r["objectives_met"] = met
				r["points"] = Campaign.points_for(e.finish_order)
		results.append(r)
	race_finished.emit(results)


func player_result() -> Dictionary:
	for r in results:
		if r.get("is_player", false):
			return r
	return {}


func player_standings() -> Array:
	var out: Array = []
	for e in entrants:
		out.append(
			{
				"name": e.driver,
				"position": e.position,
				"lap": e.lap,
				"best_lap": e.best_lap,
				"is_player": e.is_player,
				"finished": e.finished,
				"eliminated": e.eliminated
			}
		)
	return out


func countdown_value() -> int:
	return maxi(0, int(ceil(countdown_t)))


func restart_positions() -> void:
	var i := 0
	for e in entrants:
		track.place_car(e.car, e.grid_slot)
		e.spline_idx = track.nearest_index(e.car.global_position)
		e.progress = track.progress_of(e.car.global_position, e.spline_idx)
		e._prev_progress = e.progress
		i += 1
