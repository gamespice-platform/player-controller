[![Player Controller - GameSpice addon](https://raw.githubusercontent.com/gamespice-platform/player-controller/main/docs/banner.png)](https://moddingcommunity.com/a/2-gs-player-controller)

Everything that drives a player: a shared base, a first-person movement model built for prediction and reconciliation, and a third-person model with a camera rig.

Requires Godot 4.7+.

```
addons/gs_player_controller/
  core/, nodes/   intent, look, the abstract base, the switch
  fp/             first-person movement (formerly gs-fps-controller; class names unchanged)
  tp/             third-person movement and camera rig
```

You can delete `fp/` or `tp/` if you only need one. A vehicle, ladder or spectator camera can be written as another controller.

## Install / Getting started

1. Copy `addons/gs_player_controller/`, `addons/gs_player/` and `addons/gs_core/` into your project.
2. Enable all three in *Project > Project Settings > Plugins*.

```bash
git clone https://github.com/gamespice-platform/player-controller
cp -r player-controller/addons/gs_player_controller your-project/addons/   # then enable the plugin (copy gs_player and gs_core too)
```

`addons/gs_net/` is optional and only used by `GSFpsNetSync`.

Needs Godot 4.7+.

## What it does

| Feature | State |
| --- | --- |
| Deterministic first-person motor: `GSFpsCommand`, `GSFpsState`, `GSFpsMotor` | Works |
| Controller node, collision queries and camera (`GSFpsController`, `GSFpsBody`, `GSFpsView`) | Works |
| Keyboard, mouse, gamepad and touch samplers | Works |
| Layered movement tunables (defaults, JSON, `GS_FPS_*`, `--fps-*`) | Works |
| Surfaces, modifiers and custom movement modes | Works |
| Wall running, wall jump and wall slide | Works, see `docs/wall-movement.md` |
| Network sync without importing GameSpice Net (`GSFpsNetSync`) | Works, optional |
| Third-person movement (`GSTpsMotor`) | Partial: repeatable on one machine, not bit-exact against a server |

## The shared base

**Intent.** `GSPlayerIntent` says "forward, holding jump, looking here". It is not key presses and not movement, so a sampler, a replay or a server can all produce it.

```gdscript
var intent := GSPlayerIntent.make(Vector2(0, 1), GSPlayerIntent.Btn.JUMP, tick)
intent.view_yaw = look.yaw
controller.simulate(intent, delta)
```

`diff_from(previous_buttons)` fills in `pressed` and `released`. The look delta is not sent over the network; the client sends where it looks and the server clamps it.

**Look.** `GSPlayerLook` handles mouse look: pitch clamps, yaw wraps, sensitivity scales the delta.

```gdscript
look.apply(mouse_delta)
camera.basis = look.basis()
body.basis   = look.body_basis()
velocity     = look.move_direction(intent.move) * speed
```

**Switch.** `GSPlayerControllerSwitch` makes exactly one controller active and hands over position, velocity, yaw and pitch, not controller state.

```
GSPlayer
  GSPlayerControllerSwitch    default_controller = &"fp"
  GSFpsController             controller_id = &"fp"
  GSTpsController             controller_id = &"tp"
```

`set_input_enabled(false)` freezes every controller but still ticks with an empty intent, so a frozen player keeps falling.

## First-person movement

The simulation is a pure function of (state, command, delta, world), so a client can predict and a server can correct without disagreeing. `examples/movement_selftest.tscn` replays 400 commands from a snapshot and checks the same end state; `examples/surf_selftest.tscn` tests ramps. It does its own collide-and-slide, because bunny-hopping and surfing depend on the exact sliding.

| Class | Purpose |
| --- | --- |
| `GSFpsCommand` | One tick of player intent, packed to 49 bits. |
| `GSFpsState` | Everything carried between ticks. |
| `GSFpsTunables` | Every movement number, layered: defaults, JSON, `GS_FPS_*` environment, `--fps-*` command line. Also `jump_reach(rise)`, `jump_airtime(rise)`, `climb_limit()` for level designers. |
| `GSFpsMotor` | The deterministic simulation. |
| `GSFpsBody` | Collision queries: `GSFpsPhysicsBody` for real geometry, `GSFpsFlatBody` for tests. |
| `GSFpsController` | The node. Drives the motor, writes to the scene, resizes the collider. |
| `GSFpsView` | Camera, pitch, crouch height, speed FOV. Cosmetic, runs per frame. |
| `GSFpsViewMotion` | Landing dip, strafe and slide roll, wall-run lean as plain numbers, for games with their own camera. |
| `GSFpsSampler` | Keyboard, mouse and gamepad to commands. |
| `GSFpsTouchSampler` | Touch to commands. |
| `GSFpsNetSync` | What to replicate and how, without importing GameSpice Net. |
| `GSFpsSurface` | Ground behaviour such as ice, mud or a conveyor. |
| `GSFpsModifier` | A temporary change such as a speed pad, slow field, stun or launcher. |
| `GSFpsMoveMode` | A movement mode your game adds, such as a ladder, water or grapple. |

### Movement features

The defaults are a classic competitive-shooter profile (see [docs/motor.md](docs/motor.md)); `GSFpsTunables.with_profile("legacy")` gives the older set. Features marked "off" are enabled with tunables.

| Feature | Notes |
| --- | --- |
| Air-strafing and bunny-hopping | Air acceleration is capped by `max_air_wish_speed`; set it to 0 to disable. |
| Surfing | Steep slopes slide the player. |
| Stair stepping | Up to `step_height`. |
| Crouching | Resizes the collider and refuses to stand under a low ceiling. |
| Coyote time, jump buffering | Set to 0 to turn off. |
| Ground snapping | Walking down slopes and stairs stays grounded. |
| Sliding (off) | Crouch at a run; `slide_duration`, `slide_boost` and a cooldown are tunables. |
| Launch ability (off) | `launch_button` throws the player up and optionally forward, on a cooldown. |
| Wall running, wall jumping, wall slide (off) | Each is a separate tunable. |

### Extending it

- **Surfaces:** set `gs_fps_surface = "ice"` on a collider (or put it in a `surface_ice` group) and give the controller a `GSFpsSurfaceSet`.
- **Modifiers:** `GSFpsModifier` scales speed, acceleration, gravity, friction and jumping, denies movement, or applies an impulse.
- **Admin abilities:** `admin_abilities = true` registers noclip, freeze, and speed and gravity steps that the owning client predicts.
- **Movement modes:** subclass `GSFpsMoveMode`.
- **Sampling:** use a sampler, or build a `GSFpsCommand` yourself for a bot or demo.

These are part of the simulation, so they replicate and survive replays. See [docs/extending.md](docs/extending.md).

### Networking

The controller does not import GameSpice Net. Wiring it up takes about 30 lines; see [docs/networking.md](docs/networking.md). Compare `GSFpsTunables.fingerprint()` between client and server, because a config mismatch looks like packet loss.

## Third-person movement

An orbit rig on a spring arm with a swappable shoulder offset, camera-relative movement, turn-to-face, strafe-lock, coyote time and a jump buffer. `GSTpsMotor.step` relies on `move_and_slide` for collisions, so it is repeatable on one machine but not bit-exact against a server. For that, drive the first-person motor and use `tp/` only for the camera.

## Writing a controller

```gdscript
class MyController extends GSPlayerController:
    func _apply_intent(intent: GSPlayerIntent, delta: float) -> void: ...
    func _read_transform() -> Transform3D: ...
    func _write_transform(to: Transform3D) -> void: ...
    func _read_velocity() -> Vector3: ...
    func _write_velocity(v: Vector3) -> void: ...
```

The defaults read and write a `CharacterBody3D` or `CharacterBody2D`, so simple controllers can skip four of them. See `examples/controller_selftest.gd`. All docs: [docs/README.md](docs/README.md).

## Used by

### Zee's Games

Zee's Games is a collection of games I made on GameSpice, for demonstration and for fun. They show what the platform can do, and they run on live servers you can join. Anybody can create games on GameSpice, and each addon is its own repository and can be used separately from the games and from the rest of GameSpice.

All fourteen games vendor it:

- [Fatal Contact](https://zeesgames.com/fatal-contact)
- [Airdrift](https://zeesgames.com/airdrift)
- [Playlot](https://zeesgames.com/playlot)
- [Hungario](https://zeesgames.com/hungario)
- [Buses From Hell](https://zeesgames.com/buses-from-hell)
- [Smash Copter](https://zeesgames.com/smash-copter)
- [Zombie Zone](https://zeesgames.com/zombie-zone)
- [Hide n Seek](https://zeesgames.com/hide-n-seek)
- [Prop Hunt](https://zeesgames.com/prop-hunt)
- [Murder Mystery](https://zeesgames.com/murder-mystery)
- [Deathrun](https://zeesgames.com/deathrun)
- [Wipeout](https://zeesgames.com/wipeout)
- [Dangerous Delivery](https://zeesgames.com/dangerous-delivery)
- [Look At Me](https://zeesgames.com/look-at-me)

The whole collection is at [zeesgames.com](https://zeesgames.com).

## Credits

| What | Author / source | License |
| --- | --- | --- |
| Original first-person controller this one started from | [BleyChimera](https://github.com/BleyChimera) | Code basis, now under the repo MIT licence |
| Maintainer | [Christian Deacon](https://github.com/gamemann) | MIT |
| Prototype textures | [Kenney](https://www.kenney.nl/assets/prototype-textures) | CC0 |

## Documentation

- [`docs/README.md`](docs/README.md): index of the docs.
- [`docs/design.md`](docs/design.md): the contract, the switch and the third-person half.
- [`docs/motor.md`](docs/motor.md): the first-person simulation.
- [`docs/collision.md`](docs/collision.md): `GSFpsBody` and the swept query.
- [`docs/networking.md`](docs/networking.md): wiring a controller to GameSpice Net.
- [`docs/extending.md`](docs/extending.md): extending the controller.
- [`docs/testing.md`](docs/testing.md): testing.
- [`docs/api-levels.md`](docs/api-levels.md): Moved from gs_player_controller_api.gd; one line per level, newest last.
- [`docs/history.md`](docs/history.md): Bug narratives worth keeping, and the original rewrite.
- [`docs/rationale.md`](docs/rationale.md): Long reasoning that used to sit above the code, kept here so the code carries one-line docs.
- [`docs/threading.md`](docs/threading.md): With physics/3d/run_on_separate_thread, PhysicsDirectSpaceState3D is only reachable during the physics step, and CharacterBody3D.move_and_slide...
- [`docs/wall-movement.md`](docs/wall-movement.md): Wall running, wall jumping and the wall slide: entry and end, smoothness, the per-wall and per-air limits, the bits they take in net_flags, the...

## Status

GameSpice is still a big work in progress and in active development. A lot of it works, but it is not ready yet.

GameSpice and the games built on it are now over 1.5 million lines of code as a whole. There is a lot to it, and that is a big part of why things take time. It is developed by one person right now, [gamemann](https://github.com/gamemann).

Expect rough edges and breaking changes. No dates are promised. Report problems on the [issue tracker](https://github.com/gamespice-platform/player-controller/issues).

## Licence

MIT licence, see [LICENSE](LICENSE). The only closed part of the [**GameSpice**](https://gamespice.net) platform is the web back end; you can use your own instead of GameSpice's.
