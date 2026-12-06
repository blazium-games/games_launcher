extends Node
## Second launcher forwards SHOW or a blazium:// URI, then exits. Port 39219.
## The token never crosses the socket. Any local account can hold the port, so
## the listener speaks first and proves it can read the owner-only token file;
## the second launcher writes nothing until that proof checks out, and then
## sends the command encrypted and authenticated under that connection's nonce.

## Port 39219 by default. BLAZIUM_TEST_SINGLE_INSTANCE_PORT lets a second launcher run beside the first on one
## machine for live IRC tests; see single_instance_port.gd.
const SinglePort := preload("res://scripts/single_instance_port.gd")
const HOST := "127.0.0.1"
const TOKEN_PATH := "user://launcher_ipc.token"
const OwnerOnlyFile := preload("res://scripts/owner_only_file.gd")

const PROTOCOL := "BLZ-IPC1"
const NONCE_BYTES := 32
const IV_BYTES := 16
const MAX_COMMAND_BYTES := 8192
const MAX_LINE_BYTES := 4 * MAX_COMMAND_BYTES
const MAX_PEERS := 8
const PEER_TIMEOUT_MSEC := 5000
const GREETING_TIMEOUT_MSEC := 2000

var _server: TCPServer
var _peers: Array[Dictionary] = []
var _token := ""
var _port: int = SinglePort.DEFAULT_PORT


func _ready() -> void:
	if _ensure_only():
		return
	_port = SinglePort.port_from_env(OS.get_environment(SinglePort.PORT_ENV))
	_server = TCPServer.new()
	_token = _load_or_create_token()
	var err := _server.listen(_port, HOST)
	if err != OK:
		_forward_and_quit()
		return
	set_process(true)


func _ensure_only() -> bool:
	for arg in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if str(arg) == "--ensure-launcher-remote":
			return true
	return false


func _process(_delta: float) -> void:
	if _server != null:
		while _server.is_connection_available():
			var peer := _server.take_connection()
			if peer == null:
				break
			if _token.is_empty():
				peer.disconnect_from_host()
				continue
			if _peers.size() >= MAX_PEERS:
				var oldest: StreamPeerTCP = _peers.pop_front()["peer"]
				oldest.disconnect_from_host()
			var nonce := Crypto.new().generate_random_bytes(NONCE_BYTES)
			peer.put_data((greeting(_token, nonce, peer.get_connected_port()) + "\n").to_utf8_buffer())
			_peers.append({"peer": peer, "nonce": nonce, "buf": PackedByteArray(), "born": Time.get_ticks_msec()})
	var still: Array[Dictionary] = []
	for entry in _peers:
		var peer: StreamPeerTCP = entry["peer"]
		peer.poll()
		var status := peer.get_status()
		if status != StreamPeerTCP.STATUS_CONNECTED and status != StreamPeerTCP.STATUS_CONNECTING:
			continue
		if Time.get_ticks_msec() - int(entry["born"]) > PEER_TIMEOUT_MSEC:
			peer.disconnect_from_host()
			continue
		var buf: PackedByteArray = entry["buf"]
		var available := peer.get_available_bytes()
		if available > 0:
			var got: Array = peer.get_partial_data(mini(available, MAX_LINE_BYTES + 1))
			if int(got[0]) == OK:
				buf.append_array(got[1])
			entry["buf"] = buf
		var end := buf.find(10)
		if end < 0:
			if buf.size() > MAX_LINE_BYTES:
				peer.disconnect_from_host()
			else:
				still.append(entry)
			continue
		peer.disconnect_from_host()
		_handle(open_envelope(_token, entry["nonce"], buf.slice(0, end).get_string_from_utf8()))
	_peers = still


func _handle(command: String) -> void:
	if command == "SHOW":
		Shell.focus_window()
		return
	if command.begins_with("blazium://"):
		UriRouter.open_uri(command)


func allowed_command(command: String) -> String:
	var text := command.strip_edges()
	if text == "SHOW":
		return text
	if text.begins_with("blazium://") and text.length() < 2048:
		return text
	return ""


func greeting(token: String, nonce: PackedByteArray, client_port: int) -> String:
	if token.is_empty() or nonce.size() != NONCE_BYTES:
		return ""
	return "%s %s %s" % [PROTOCOL, nonce.hex_encode(), _server_proof(token, nonce, client_port).hex_encode()]


## Returns the listener's nonce when the greeting proves it holds the token for
## this connection, or an empty array.
func verify_greeting(token: String, line: String, client_port: int) -> PackedByteArray:
	var none := PackedByteArray()
	if token.is_empty():
		return none
	var parts := line.strip_edges().split(" ", false)
	if parts.size() != 3 or parts[0] != PROTOCOL:
		return none
	var nonce := _unhex(parts[1])
	var proof := _unhex(parts[2])
	if nonce.size() != NONCE_BYTES or proof.is_empty():
		return none
	if not Crypto.new().constant_time_compare(proof, _server_proof(token, nonce, client_port)):
		return none
	return nonce


func seal(token: String, nonce: PackedByteArray, command: String) -> String:
	var plain := allowed_command(command).to_utf8_buffer()
	if token.is_empty() or nonce.size() != NONCE_BYTES or plain.is_empty() or plain.size() > MAX_COMMAND_BYTES:
		return ""
	var iv := Crypto.new().generate_random_bytes(IV_BYTES)
	var pad := 16 - plain.size() % 16
	for i in pad:
		plain.append(pad)
	var aes := AESContext.new()
	if aes.start(AESContext.MODE_CBC_ENCRYPT, _cipher_key(token, nonce), iv) != OK:
		return ""
	var sealed := aes.update(plain)
	aes.finish()
	var mac := _client_proof(token, nonce, iv, sealed)
	return "%s %s %s %s" % [PROTOCOL, iv.hex_encode(), sealed.hex_encode(), mac.hex_encode()]


## Returns the allowed command inside an envelope sealed for this connection's
## nonce, or "".
func open_envelope(token: String, nonce: PackedByteArray, line: String) -> String:
	if token.is_empty() or nonce.size() != NONCE_BYTES:
		return ""
	var parts := line.strip_edges().split(" ", false)
	if parts.size() != 4 or parts[0] != PROTOCOL:
		return ""
	var iv := _unhex(parts[1])
	var sealed := _unhex(parts[2])
	var mac := _unhex(parts[3])
	if iv.size() != IV_BYTES or sealed.is_empty() or sealed.size() % 16 != 0 or mac.is_empty():
		return ""
	if not Crypto.new().constant_time_compare(mac, _client_proof(token, nonce, iv, sealed)):
		return ""
	var aes := AESContext.new()
	if aes.start(AESContext.MODE_CBC_DECRYPT, _cipher_key(token, nonce), iv) != OK:
		return ""
	var plain := aes.update(sealed)
	aes.finish()
	var pad := int(plain[plain.size() - 1])
	if pad < 1 or pad > 16:
		return ""
	return allowed_command(plain.slice(0, plain.size() - pad).get_string_from_utf8())


func _server_proof(token: String, nonce: PackedByteArray, client_port: int) -> PackedByteArray:
	var msg := ("%s/server/%d/" % [PROTOCOL, client_port]).to_utf8_buffer() + nonce
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, token.to_utf8_buffer(), msg)


func _client_proof(token: String, nonce: PackedByteArray, iv: PackedByteArray, sealed: PackedByteArray) -> PackedByteArray:
	var msg := ("%s/client/" % PROTOCOL).to_utf8_buffer() + nonce + iv + sealed
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, token.to_utf8_buffer(), msg)


func _cipher_key(token: String, nonce: PackedByteArray) -> PackedByteArray:
	var msg := ("%s/key/" % PROTOCOL).to_utf8_buffer() + nonce
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, token.to_utf8_buffer(), msg)


func _unhex(text: String) -> PackedByteArray:
	if text.is_empty() or text.length() % 2 != 0 or not text.is_valid_hex_number(false):
		return PackedByteArray()
	return text.hex_decode()


func _load_or_create_token() -> String:
	var existing := OwnerOnlyFile.read(TOKEN_PATH).strip_edges()
	if existing.length() >= 32:
		return existing
	var fresh := _random_token()
	if not OwnerOnlyFile.write(TOKEN_PATH, fresh):
		return ""
	return fresh


func _random_token() -> String:
	var crypto := Crypto.new()
	return crypto.generate_random_bytes(32).hex_encode()


func command_message(args: PackedStringArray) -> String:
	for arg in args:
		var text := str(arg).strip_edges()
		if text.begins_with("blazium://") and text.length() < 2048:
			return text
	return "SHOW"


func _forward_and_quit() -> void:
	var msg := command_message(OS.get_cmdline_user_args() + OS.get_cmdline_args())
	if _token.is_empty() or not _forward(msg):
		var text := "Could not confirm that the program on port %d is this account's Blazium launcher, so nothing was sent to it." % _port
		printerr(text)
		if DisplayServer.get_name() != "headless":
			OS.alert(text, "Blazium Games")
		get_tree().quit(1)
		return
	get_tree().quit(0)


func _forward(msg: String) -> bool:
	var peer := StreamPeerTCP.new()
	if peer.connect_to_host(HOST, _port) != OK:
		return false
	var buf := PackedByteArray()
	var waited := 0
	while waited < GREETING_TIMEOUT_MSEC:
		peer.poll()
		var status := peer.get_status()
		if status == StreamPeerTCP.STATUS_CONNECTED and peer.get_available_bytes() > 0:
			var got: Array = peer.get_partial_data(mini(peer.get_available_bytes(), 1024))
			if int(got[0]) != OK:
				break
			buf.append_array(got[1])
			var end := buf.find(10)
			if end >= 0:
				var nonce := verify_greeting(_token, buf.slice(0, end).get_string_from_utf8(), peer.get_local_port())
				if nonce.is_empty():
					break
				var envelope := seal(_token, nonce, msg)
				if envelope.is_empty():
					break
				var sent := peer.put_data((envelope + "\n").to_utf8_buffer()) == OK
				peer.disconnect_from_host()
				return sent
			if buf.size() > 1024:
				break
		elif status != StreamPeerTCP.STATUS_CONNECTED and status != StreamPeerTCP.STATUS_CONNECTING:
			break
		OS.delay_msec(20)
		waited += 20
	peer.disconnect_from_host()
	return false
