class_name GSFpsWallProbe
extends RefCounted

## Finds the wall a remote player is running along, which is not replicated: the wire has the run's bits but not
## [member GSFpsState.wall_normal], so two rays to either side of the velocity at chest height give the side
## without adding a field to the full state word.

static var _native: RefCounted = ClassDB.instantiate(&"GSSimFpsWallProbe")


## The nearest near-vertical wall's normal beside [param position] (the feet), or ZERO.
# native-twin: GSSimFpsWallProbe.find
static func find(space: PhysicsDirectSpaceState3D, position: Vector3, velocity: Vector3, mask: int, reach: float = 1.0, chest: float = 1.0) -> Vector3:
	return _native.find(space, position, velocity, mask, reach, chest)
