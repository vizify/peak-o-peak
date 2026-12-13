extends Area2D

var key_holder_peer_id: int = 0		#0 for 'no one holds the key', else the peer id

func _enter_tree():
	set_multiplayer_authority(1)

func is_collected():
	return not key_holder_peer_id == 0

func is_held_by(peer_id: int):	
	return is_collected() and peer_id == key_holder_peer_id
	
@rpc("authority", "call_local", "reliable")
func _apply_collected(peer_id: int):
	key_holder_peer_id = peer_id
	visible = false
	set_deferred("monitoring", false)
	set_deferred("monitorable", false)
	
	for player in get_tree().get_nodes_in_group("player"):
		player.has_key = (player.get_multiplayer_authority() == peer_id)
		
	print("Key collected by peer ", peer_id)

@rpc("any_peer", "call_remote", "reliable")
func _request_collect():
	if not is_collected() and multiplayer.is_server():
		_apply_collected.rpc(multiplayer.get_remote_sender_id())

func _on_body_entered(body):
	#print("key entered")
	if body.is_in_group("player") and not is_collected() and body.is_multiplayer_authority():
		if not multiplayer.has_multiplayer_peer() or multiplayer.is_server():
			_apply_collected.rpc(body.get_multiplayer_authority())
		else:
			_request_collect.rpc_id(1)	

@rpc("any_peer", "call_remote", "reliable")
func _request_state_sync():
	if is_collected() and multiplayer.is_server():
		_apply_collected.rpc_id(multiplayer.get_remote_sender_id(), key_holder_peer_id)

func _on_peer_disconnected(peer_id: int):
	if multiplayer.is_server() and key_holder_peer_id == peer_id:
		var door = get_tree().get_first_node_in_group("door")
		if door == null or not door.get("is_opened"):
			_reset_key.rpc()

@rpc("authority", "call_local", "reliable")
func _reset_key():
	key_holder_peer_id = 0
	visible = true
	set_deferred("monitoring", true)
	set_deferred("monitorable", true)
	
func _ready():
	add_to_group("key")
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	if not multiplayer.is_server() and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		_request_state_sync.rpc_id(1)

func _on_connected_to_server():
	if not multiplayer.is_server():
		_request_state_sync.rpc_id(1)
