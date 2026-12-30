extends "gs_fps_motor_native.gd"

## A tick's wish to sprint, a layer of its own to keep [GSFpsMotor] under the size gate.


func _wants_sprint(command: GSFpsCommand) -> bool:
	var t := tunables
	return (
		t.can_sprint and (command.buttons & GSFpsCommand.BUTTON_SPRINT) != 0
		and command.move.length_squared() > 0.0001 and not _effects.deny_move
		and not (t.can_crouch and (command.buttons & GSFpsCommand.BUTTON_CROUCH))
		and not (t.can_walk and (command.buttons & GSFpsCommand.BUTTON_WALK))
	)
