extends RefCounted
## The statics of the [GSFpsMotor] chain, held outside it: a static var read by an instance method of a subclassed base
## script keeps the whole loaded script graph alive at exit (Godot 4.7). Keys are script ids, never Scripts.

## Controller script id -> whether it overrides [code]_on_pre_simulate[/code].
static var pre_own: Dictionary[int, bool] = {}
