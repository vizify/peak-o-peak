extends MultiplayerSpawner

@export var network_player: PackedScene
@export var spawn_pos: Vector2 = Vector2(100, 200)

var _client_ready_sent: bool = false

func _has_active_network_peer() -> bool:
	return (
		multiplayer.has_multiplayer_peer()
		and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)
		and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED
	)

func _enter_tree() -> void:
	Networkhandler.active_spawner = self

func _exit_tree() -> void:
	if Networkhandler.active_spawner == self:
		Networkhandler.active_spawner = null

func _ready() -> void:
	multiplayer.peer_disconnected.connect(remove_player)
	multiplayer.server_disconnected.connect(func(): _client_ready_sent = false)
	Networkhandler.server_started.connect(func(): spawn_player(1))
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	
	await get_tree().create_timer(0.2).timeout
	
	if _has_active_network_peer():
		if multiplayer.is_server():
			spawn_player(1)
			for id in multiplayer.get_peers():
				spawn_player(id)
		else:
			_on_connected_to_server()

func _on_connected_to_server() -> void:
	if _client_ready_sent or not _has_active_network_peer() or multiplayer.is_server():
		return
	_client_ready_sent = true
	Networkhandler.notify_level_ready.rpc_id(1)

func _collect_existing_players(parent: Node) -> Array[Dictionary]:
	var players: Array[Dictionary] = []
	for child in parent.get_children():
		if child.is_in_group("player") and child.name.is_valid_int():
			players.append({
				"id": child.name.to_int(),
				"position": child.position,
			})
	return players

func handle_client_level_ready(client_id: int) -> void:
	if not _has_active_network_peer() or not multiplayer.is_server():
		return
	var parent = get_node(spawn_path)
	var is_new_player := not parent.has_node(str(client_id))

	# Only spawn the newly joined client — never free or respawn existing players.
	if is_new_player:
		spawn_player(client_id)

	var all_players := _collect_existing_players(parent)

	# Ensure the joining client has every existing player plus itself (handles late-join
	# scene switches where MultiplayerSpawner missed the initial peer_connected packets).
	Networkhandler.ensure_players_in_level.rpc_id(client_id, all_players)

	# Ensure other already-connected clients also receive the newly spawned client if their
	# MultiplayerSpawner path cache was skipped during an earlier late join.
	if is_new_player:
		var new_node := parent.get_node_or_null(str(client_id))
		var new_pos: Vector2 = new_node.position if new_node is Node2D else spawn_pos
		var new_player_data := [{"id": client_id, "position": new_pos}]
		for peer_id in multiplayer.get_peers():
			if peer_id != client_id:
				Networkhandler.ensure_players_in_level.rpc_id(peer_id, new_player_data)

func ensure_local_players(players_data: Array) -> void:
	if not _has_active_network_peer() or multiplayer.is_server():
		return
	# Let any pending MultiplayerSpawner packets settle first to avoid duplicate nodes.
	await get_tree().process_frame
	await get_tree().process_frame
	var parent = get_node(spawn_path)
	for entry in players_data:
		var id: int = entry["id"]
		if not parent.has_node(str(id)):
			var player = network_player.instantiate()
			player.name = str(id)
			player.position = entry["position"]
			parent.add_child(player, true)

func spawn_player(id: int, pos: Vector2 = spawn_pos) -> void:
	if not _has_active_network_peer() or not multiplayer.is_server():
		return
	var parent = get_node(spawn_path)
	if parent.has_node(str(id)):
		return
	var player = network_player.instantiate()
	player.name = str(id)
	player.position = pos
	parent.add_child(player, true)

func remove_player(id: int) -> void:
	var parent = get_node_or_null(spawn_path)
	if parent == null:
		return
	var player = parent.get_node_or_null(str(id))
	if player:
		player.queue_free()
