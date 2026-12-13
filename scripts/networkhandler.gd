extends Node

signal server_started

const IP_ADDRESS: String = "localhost"
const PORT : int = 30055
const MAX_CLIENT: int = 10

var peer: ENetMultiplayerPeer
var current_level: String = ""
var waiting_to_join: bool = false
var target_ip: String = IP_ADDRESS
var active_spawner: Node = null

func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)

# Create server
func start_server() -> void:
	if (
		multiplayer.has_multiplayer_peer()
		and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)
		and multiplayer.is_server()
		and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED
	):
		return
	waiting_to_join = false
	peer = ENetMultiplayerPeer.new()
	peer.create_server(PORT, MAX_CLIENT)
	multiplayer.multiplayer_peer = peer
	server_started.emit()

# Create client
func start_client(ip: String = IP_ADDRESS) -> void:
	if (
		multiplayer.has_multiplayer_peer()
		and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)
		and not multiplayer.is_server()
		and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED
	):
		return
	target_ip = ip
	waiting_to_join = true
	peer = ENetMultiplayerPeer.new()
	peer.create_client(ip, PORT)
	multiplayer.multiplayer_peer = peer

func _on_connected_to_server() -> void:
	waiting_to_join = false

func _on_connection_failed() -> void:
	# If client clicked Join before Host started the server, keep retrying
	if waiting_to_join:
		start_client(target_ip)

func _on_peer_connected(id: int) -> void:
	# If the host is already in a level when a client joins, send the client to that level
	if multiplayer.is_server() and current_level != "":
		load_level.rpc_id(id, current_level)

@rpc("call_local", "reliable")			#Switch scenes for both host and all connected clients
func load_level(scene_path: String) -> void:
	current_level = scene_path
	get_tree().change_scene_to_file(scene_path)

func _get_active_spawner() -> Node:
	if is_instance_valid(active_spawner):
		return active_spawner
	var scene := get_tree().current_scene
	if scene == null:
		return null
	return scene.get_node_or_null("MultiplayerSpawner")

@rpc("any_peer", "reliable")
func notify_level_ready() -> void:
	if not multiplayer.is_server():
		return
	var spawner := _get_active_spawner()
	if spawner and spawner.has_method("handle_client_level_ready"):
		spawner.handle_client_level_ready(multiplayer.get_remote_sender_id())

@rpc("authority", "call_remote", "reliable")
func ensure_players_in_level(players_data: Array) -> void:
	if multiplayer.is_server():
		return
	var spawner := _get_active_spawner()
	if spawner and spawner.has_method("ensure_local_players"):
		spawner.ensure_local_players(players_data)

@rpc("any_peer", "call_remote", "unreliable_ordered")
func sync_player_position(pos: Vector2) -> void:
	var spawner := _get_active_spawner()
	if spawner == null:
		return
	var parent := spawner.get_node_or_null(spawner.spawn_path)
	if parent == null:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var player := parent.get_node_or_null(str(sender_id))
	if player is Node2D and not player.is_multiplayer_authority():
		player.position = pos
