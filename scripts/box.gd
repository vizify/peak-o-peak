extends RigidBody2D

@export var required_players: int = 2
@export var max_push_impulse: float = 50.0

# Optional Area2D-Node als Kind der Box, um Spieler in der Nähe zu zählen
@onready var interaction_area: Area2D = get_node_or_null("Area2D")

var _is_client_proxy: bool = false
var _last_synced_transform: Transform2D = Transform2D()


func _enter_tree() -> void:
	set_multiplayer_authority(1)


func _ready() -> void:
	if not is_in_group("object"):
		add_to_group("object")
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
		_is_client_proxy = false
		freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
		freeze = false
		sleeping = false
	else:
		# Use FREEZE_MODE_STATIC on clients so GodotPhysics2D updates the hitbox
		# transform immediately whenever MultiplayerSynchronizer moves the box.
		_is_client_proxy = true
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


func _physics_process(_delta: float) -> void:
	if not _has_physics_authority():
		if not _is_client_proxy or not freeze or freeze_mode != RigidBody2D.FREEZE_MODE_STATIC:
			_sync_authority_state()
		else:
			_sync_physics_transform()
		return

	if _is_client_proxy:
		_sync_authority_state()

	if interaction_area == null or required_players <= 1:
		return

	# Zähle, wie viele Spieler sich im Erfassungsbereich (Area2D) befinden
	var overlapping_bodies := interaction_area.get_overlapping_bodies()
	var current_players := 0

	for body in overlapping_bodies:
		if body.is_in_group("player"):
			current_players += 1

	# Logik: Wenn genug Spieler da sind, befreien wir die Box
	if current_players >= required_players:
		freeze = false
		sleeping = false
	else:
		# Wichtig: contact_monitor muss im RigidBody aktiviert sein!
		if is_on_ground():
			freeze = true
		else:
			freeze = false


func push(impulse: Vector2) -> void:
	if impulse == Vector2.ZERO:
		return
	var clamped_impulse := impulse.limit_length(max_push_impulse)
	if _has_physics_authority():
		if not freeze:
			sleeping = false
			apply_central_impulse(clamped_impulse)
	elif _is_connected_client():
		_apply_push_rpc.rpc_id(1, clamped_impulse)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _apply_push_rpc(impulse: Vector2) -> void:
	if not _has_physics_authority() or freeze:
		return
	sleeping = false
	apply_central_impulse(impulse.limit_length(max_push_impulse))


# Hilfsfunktion zur sauberen Boden-Erkennung
func is_on_ground() -> bool:
	for body in get_colliding_bodies():
		if not body.is_in_group("player"):
			# Optional: Prüfen, ob die Kollision von unten kommt (Boden)
			return true
	return false
