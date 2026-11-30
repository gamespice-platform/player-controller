extends RefCounted
## The statics of the [GSFpsMotor] chain, held outside it: a static var read by an instance method of a subclassed base
## script keeps the whole loaded script graph alive at exit (Godot 4.7). Keys are script ids, never Scripts.

## Backs [member GSFpsMotor.native_tick].
static var native_tick := true
## Backs [member GSFpsMotor.native_full].
static var native_full := true
## -1 not asked yet, else whether GameSpice Sim's whole tick slows a run after a wall jump ([code]runs_after_wall_jump[/code]).
static var runs_after_wall_jump := -1
## -1 not asked yet, else whether GameSpice Sim's whole tick applies edge friction ([code]has_edge_friction[/code]).
static var edge_known := -1
## -1 not asked yet, else whether GameSpice Sim's whole tick runs a custom mode's tail ([code]has_swim[/code]).
static var custom_known := -1
## Controller script id -> whether it overrides [code]_on_pre_simulate[/code].
static var pre_own: Dictionary[int, bool] = {}
