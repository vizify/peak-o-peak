extends RigidBody2D

@export var required_players: int = 2
@export var max_push_impulse: float = 50.0
@export var horizontal_damp: float = 4.0
@export var max_fall_speed: float = 1200.0
@export var floor_check_distance: float = 2.0
@export var floor_min_normal_dot: float = 0.7

# Optional Area2D-Node als Kind der Box, um Spieler in der Nähe zu zählen
@onready var interaction_area: Area2D = get_node_or_null("Area2D")

var _is_client_proxy: bool = false
var _last_synced_transform: Transform2D = Transform2D()
var _velocity: Vector2 = Vector2.ZERO
var _on_ground: bool = false


func _enter_tree() -> void:
	set_multiplayer_authority(1)


func _ready() -> void:
	if not is_in_group("object"):
		add_to_group("object")
	lock_rotation = true
	multiplayer.connected_to_server.connect(_sync_authority_state)
	multiplayer.server_disconnected.connect(_sync_authority_state)
	_sync_authority_state()


func _has_physics_authority() -> bool:
	return not multiplayer.has_multiplayer_peer() or multiplayer.is_server()


func _is_connected_client() -> bool:
	return (
		multiplayer.has_multiplayer_peer()
		and not multiplayer.is_server()
		and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED
	)


func _sync_authority_state() -> void:
	if _has_physics_authority():
		# Run swept kinematic motion on the physics authority so boxes fall cleanly
		# when unsupported and glide smoothly across TileMap floors without seam snagging.
		_is_client_proxy = false
		_velocity = Vector2.ZERO
		linear_velocity = Vector2.ZERO
		angular_velocity = 0.0
		freeze_mode = RigidBody2D.FREEZE_MODE_KINEMATIC
		freeze = true
		sleeping = false
		_on_ground = _test_floor_below()
	else:
		# Use FREEZE_MODE_STATIC on clients so GodotPhysics2D updates the hitbox
		# transform immediately whenever MultiplayerSynchronizer moves the box.
		_is_client_proxy = true
		_velocity = Vector2.ZERO
		_on_ground = false
		linear_velocity = Vector2.ZERO
		angular_velocity = 0.0
		freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
		freeze = true
		_sync_physics_transform(true)


func _sync_physics_transform(force: bool = false) -> void:
	var current_transform := global_transform
	if force or current_transform != _last_synced_transform:
		PhysicsServer2D.body_set_state(get_rid(), PhysicsServer2D.BODY_STATE_TRANSFORM, current_transform)
		_last_synced_transform = current_transform


func _get_gravity_vector() -> Vector2:
	var gravity_dir: Vector2 = ProjectSettings.get_setting("physics/2d/default_gravity_vector", Vector2.DOWN)
	var gravity_mag: float = ProjectSettings.get_setting("physics/2d/default_gravity", 980.0)
	return gravity_dir * gravity_mag * gravity_scale


func _physics_process(delta: float) -> void:
	if not _has_physics_authority():
		if not _is_client_proxy or not freeze or freeze_mode != RigidBody2D.FREEZE_MODE_STATIC:
			_sync_authority_state()
		else:
			_sync_physics_transform()
		return

	if _is_client_proxy or not freeze or freeze_mode != RigidBody2D.FREEZE_MODE_KINEMATIC:
		_sync_authority_state()

	var can_push := _can_be_pushed()

	# Horizontal motion & damping (locked on floor if not enough players are present)
	if not can_push and _on_ground:
		_velocity.x = 0.0
	else:
		_velocity.x *= maxf(0.0, 1.0 - horizontal_damp * delta)
		if absf(_velocity.x) < 0.5:
			_velocity.x = 0.0

	if not is_zero_approx(_velocity.x):
		var h_collision := move_and_collide(Vector2(_velocity.x * delta, 0.0))
		if h_collision != null:
			var h_collider := h_collision.get_collider()
			if h_collider is Node and h_collider.is_in_group("object") and h_collider.has_method("push"):
				h_collider.push(Vector2(_velocity.x * mass * 0.5, 0.0))
			if _is_environment_floor(h_collider, h_collision.get_normal()):
				move_and_collide(h_collision.get_remainder().slide(h_collision.get_normal()))
			else:
				_velocity.x = 0.0

	# Vertical gravity: falls whenever the hitbox does not hit an environment floor
	var gravity_y := _get_gravity_vector().y
	_velocity.y = minf(_velocity.y + gravity_y * delta, max_fall_speed)

	var v_collision := move_and_collide(Vector2(0.0, _velocity.y * delta))
	if v_collision == null:
		_on_ground = false
	elif _is_environment_floor(v_collision.get_collider(), v_collision.get_normal()):
		_velocity.y = 0.0
		_on_ground = true
	else:
		_on_ground = false
		var slide_motion := v_collision.get_remainder().slide(v_collision.get_normal())
		if not slide_motion.is_zero_approx():
			var slide_collision := move_and_collide(slide_motion)
			if slide_collision != null and _is_environment_floor(slide_collision.get_collider(), slide_collision.get_normal()):
				_velocity.y = 0.0
				_on_ground = true


func _get_nearby_player_count() -> int:
	if interaction_area == null:
		return 0
	var current_players := 0
	for body in interaction_area.get_overlapping_bodies():
		if body.is_in_group("player"):
			current_players += 1
	return current_players


func _can_be_pushed() -> bool:
	if interaction_area != null and required_players > 1:
		return _get_nearby_player_count() >= required_players
	return true


func _sanitize_push_impulse(impulse: Vector2) -> Vector2:
	return Vector2(impulse.x, 0.0).limit_length(max_push_impulse)


func _apply_horizontal_impulse(impulse: Vector2) -> void:
	_velocity.x += impulse.x / maxf(mass, 0.001)


func push(impulse: Vector2) -> void:
	var horizontal_impulse := _sanitize_push_impulse(impulse)
	if horizontal_impulse == Vector2.ZERO:
		return
	if _has_physics_authority():
		if _can_be_pushed():
			_apply_horizontal_impulse(horizontal_impulse)
	elif _is_connected_client():
		_apply_push_rpc.rpc_id(1, horizontal_impulse)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _apply_push_rpc(impulse: Vector2) -> void:
	if not _has_physics_authority() or not _can_be_pushed():
		return
	var horizontal_impulse := _sanitize_push_impulse(impulse)
	if horizontal_impulse == Vector2.ZERO:
		return
	_apply_horizontal_impulse(horizontal_impulse)


func _is_environment_floor(collider: Object, normal: Vector2) -> bool:
	if collider is Node and collider.is_in_group("player"):
		return false
	return normal.dot(Vector2.UP) >= floor_min_normal_dot


func _test_floor_below() -> bool:
	var collision := KinematicCollision2D.new()
	if not test_move(global_transform, Vector2(0.0, floor_check_distance), collision):
		return false
	return _is_environment_floor(collision.get_collider(), collision.get_normal())


# Hilfsfunktion zur sauberen Boden-Erkennung anhand der Box-Hitbox
func is_on_ground() -> bool:
	return _on_ground and _test_floor_below()
