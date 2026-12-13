extends CharacterBody2D

const SPEED : float = 500
const JUMP_VELOCITY : float = -500.0
const GRAVITY_MULTIPLIER : float = 2.0
const PUSH_IMPULSE : float = 10.0
const SPAWN_POS : Vector2 = Vector2(100, 400)

var in_win_zone = false
var has_key = false
var was_on_floor = false

func _ready() -> void:
	if is_multiplayer_authority():
		var cam := get_node_or_null("Camera2D")
		if cam:
			cam.make_current()
		var base_pos := SPAWN_POS
		var spawner = get_parent().get_node_or_null("MultiplayerSpawner")
		if spawner and "spawn_pos" in spawner:
			base_pos = spawner.spawn_pos
		if position == Vector2.ZERO or position == base_pos:
			var peers := [multiplayer.get_unique_id()]
			for p in multiplayer.get_peers():
				peers.append(p)
			peers.sort()
			var idx := peers.find(name.to_int())
			if idx < 0:
				idx = 0
			position = base_pos + Vector2(idx * 45.0, 0.0)

func _enter_tree() -> void:
	set_multiplayer_authority(name.to_int())

func _physics_process(delta: float) -> void:
	if !is_multiplayer_authority(): return
	
	# Add the gravity.
	was_on_floor = is_on_floor()
	if not is_on_floor():
		velocity += get_gravity() * delta * GRAVITY_MULTIPLIER


	# Handle jump.
	if Input.is_action_just_pressed("jump") and is_on_floor():
		velocity.y = JUMP_VELOCITY

	# Get the input direction and handle the movement/deceleration.
	# As good practice, you should replace UI actions with custom gameplay actions.
	var direction := Input.get_axis("move_left", "move_right")
	if direction:
		velocity.x = direction * SPEED
	else:
		velocity.x = move_toward(velocity.x, 0, SPEED)
	
	move_and_slide()
	
	if (
		multiplayer.has_multiplayer_peer()
		and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)
		and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED
	):
		Networkhandler.sync_player_position.rpc(position)
	
	var pushed_objects: Array[Object] = []
	for i in range(get_slide_collision_count()):
		var collision = get_slide_collision(i)
		var collider = collision.get_collider()
		if collider is Node and collider.is_in_group("object") and collider not in pushed_objects:
			pushed_objects.append(collider)
			var impulse := -collision.get_normal() * PUSH_IMPULSE
			if collider.has_method("push"):
				collider.push(impulse)
			elif collider is RigidBody2D and not collider.freeze:
				collider.apply_central_impulse(impulse)
			
	
	if in_win_zone and Input.is_action_just_pressed("jump") and has_key and was_on_floor:
		win()

func win():
	print("You Win!")
