class_name SimulatedPoseProvider
extends PoseProvider
## Demo mode: a virtual dancer stands in for the player when there is no camera.
## Great for trying the game on a PC, recording trailers, and automated smoke tests.

var dancer: SimulatedDancer
var time_source: Callable    ## Returns the song time; when unset, a free-running clock is used.
var time_scale := 1.0

var _clock := 0.0


func provider_name() -> String:
	return "Demo dancer (no camera)"


func start() -> void:
	if dancer == null:
		dancer = SimulatedDancer.new(PoseLibrary.load_default(), null, 0.9, 11)
	_set_status("Demo mode: a virtual dancer plays for you")


func set_chart(chart: Choreography, skill: float, source: Callable, scale := 1.0, dancer_seed := 11) -> void:
	if dancer == null:
		start()
	dancer.setup(chart, skill, dancer_seed)
	time_source = source
	time_scale = scale


func clear_chart() -> void:
	if dancer != null:
		dancer.setup(null, dancer.skill, 11)
	time_source = Callable()
	time_scale = 1.0


func poll() -> PoseFrame:
	if dancer == null:
		return null
	var dt := get_process_delta_time() * time_scale
	_clock += dt
	var t := _clock
	if time_source.is_valid():
		t = float(time_source.call())
	return dancer.update(t, dt)
