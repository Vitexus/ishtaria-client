extends SceneTree
## The walk requests share one kept-alive connection: a local stand-in server counts the connections.

const CHANNEL := preload("res://scripts/move_channel.gd")

var _failures := 0
var _server := TCPServer.new()
var _peers: Array[StreamPeerTCP] = []
var _text: Array[String] = []
var _accepted := 0
## What the stand-in answers next: "ok", "close" (ends the connection) or "silent".
var _mode := "ok"

func _initialize() -> void:
	_run.call_deferred()

func _check(condition: bool, description: String) -> void:
	if not condition:
		_failures += 1
		push_error(description)

func _serve() -> void:
	if _server.is_connection_available():
		_peers.append(_server.take_connection())
		_text.append("")
		_accepted += 1
	for index in _peers.size():
		var peer := _peers[index]
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED or peer.get_available_bytes() == 0:
			continue
		_text[index] += peer.get_utf8_string(peer.get_available_bytes())
		if not _text[index].ends_with("}") or _mode == "silent":
			continue
		_text[index] = ""
		var extra := "Connection: close\r\n" if _mode == "close" else ""
		peer.put_data(("HTTP/1.1 200 OK\r\nContent-Length: 11\r\n%s\r\n{\"ok\":true}" % extra).to_utf8_buffer())
		if _mode == "close":
			peer.disconnect_from_host()

## Sends one request and waits for its answer: [result, code, body].
func _ask(channel: Node, url: String) -> Array:
	var answer: Array = []
	var sent: bool = channel.post(url, PackedStringArray(["Content-Type: application/json"]), "{\"a\":1}", func(result: int, code: int, body: PackedByteArray) -> void:
		answer.append_array([result, code, body.get_string_from_utf8()]))
	_check(sent, "The request starts")
	var until := Time.get_ticks_msec() + 5000
	while answer.is_empty() and Time.get_ticks_msec() < until:
		_serve()
		await process_frame
	return answer

func _run() -> void:
	var port := 0
	for candidate in range(17411, 17431):
		if _server.listen(candidate, "127.0.0.1") == OK:
			port = candidate
			break
	_check(port != 0, "A free local port")
	var url := "http://127.0.0.1:%d/api/players/me/move" % port
	var channel := CHANNEL.new()
	root.add_child(channel)
	await process_frame
	for round in 3:
		var answer := await _ask(channel, url)
		_check(answer == [HTTPRequest.RESULT_SUCCESS, 200, "{\"ok\":true}"], "Answer %d arrives: %s" % [round, answer])
	_check(_accepted == 1, "Three requests share one connection, not %d" % _accepted)
	_mode = "close"
	var closing := await _ask(channel, url)
	_check(closing.size() == 3 and closing[1] == 200, "The answer of a closing server still counts: %s" % [closing])
	_mode = "ok"
	var reopened := await _ask(channel, url)
	_check(reopened.size() == 3 and reopened[1] == 200 and _accepted == 2, "A closed connection is opened again: %s, %d" % [reopened, _accepted])
	_mode = "silent"
	var lost := await _ask(channel, url)
	_check(lost.size() == 3 and lost[0] == HTTPRequest.RESULT_TIMEOUT, "A silent server times out: %s" % [lost])
	_mode = "ok"
	var after := await _ask(channel, url)
	_check(after.size() == 3 and after[1] == 200 and _accepted == 3, "Walking goes on after a timeout: %s" % [after])
	channel.post(url, PackedStringArray(), "{}", func(_r: int, _c: int, _b: PackedByteArray) -> void: _check(false, "A cancelled request calls nothing back"))
	channel.cancel()
	_check(not channel.pending, "Cancel frees the channel")
	for _frame in 5:
		_serve()
		await process_frame
	channel.queue_free()
	_server.stop()
	print("Move channel: %d failures" % _failures)
	quit(1 if _failures else 0)
