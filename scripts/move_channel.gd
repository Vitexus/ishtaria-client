extends Node
## One kept-alive HTTP connection for the walk requests, which go out up to ten a second.
## `HTTPRequest` opens a new TCP and TLS connection for each one, several frames of handshake, so on
## a busy machine or a slow line the character moved only about once a second and jerked. Here the
## connection stays open and a request costs one round trip. One request is in flight at a time.

const TIMEOUT_MS := 2000
const BODY_LIMIT := 2048

var pending := false
var _client := HTTPClient.new()
## Scheme, host and port of the open connection.
var _peer := ""
var _path := ""
var _headers := PackedStringArray()
var _body := ""
var _done := Callable()
var _sent := false
var _close_after := false
var _received := PackedByteArray()
var _deadline := 0

## Starts a POST; `done(result, code, body)` is called once, with an `HTTPRequest.RESULT_*` result.
func post(url: String, headers: PackedStringArray, body: String, done: Callable) -> bool:
	if pending:
		return false
	var pattern := RegEx.create_from_string("^(https?)://(\\[[^\\]]+\\]|[^/:?#]+)(?::([0-9]{1,5}))?(/[^#]*)?$")
	var parts := pattern.search(url)
	if parts == null:
		return false
	var secure := parts.get_string(1) == "https"
	var host := parts.get_string(2).trim_prefix("[").trim_suffix("]")
	var port := int(parts.get_string(3)) if not parts.get_string(3).is_empty() else (443 if secure else 80)
	var peer := "%s://%s:%d" % [parts.get_string(1), host, port]
	_client.poll()
	if peer != _peer or _client.get_status() != HTTPClient.STATUS_CONNECTED:
		_client.close()
		if _client.connect_to_host(host, port, TLSOptions.client() if secure else null) != OK:
			return false
		_peer = peer
	_path = parts.get_string(4) if not parts.get_string(4).is_empty() else "/"
	_headers = headers
	_body = body
	_done = done
	_sent = false
	_close_after = false
	_received = PackedByteArray()
	_deadline = Time.get_ticks_msec() + TIMEOUT_MS
	pending = true
	_advance()
	return true

## Drops the request in flight without calling back, and the connection with it.
func cancel() -> void:
	pending = false
	_done = Callable()
	_client.close()

func _process(_delta: float) -> void:
	if pending:
		_advance()

func _exit_tree() -> void:
	cancel()

## Takes every step that needs no further waiting, so a fast answer costs no extra frames.
func _advance() -> void:
	_client.poll()
	match _client.get_status():
		HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_REQUESTING:
			pass
		HTTPClient.STATUS_CONNECTED:
			if not _sent:
				_sent = true
				if _client.request(HTTPClient.METHOD_POST, _path, _headers, _body) != OK:
					_finish(HTTPRequest.RESULT_CONNECTION_ERROR)
					return
				_client.poll()
			elif _client.has_response():
				# An answer without a body.
				_finish(HTTPRequest.RESULT_SUCCESS)
				return
		HTTPClient.STATUS_BODY:
			_note_headers()
			while _client.get_status() == HTTPClient.STATUS_BODY:
				var chunk := _client.read_response_body_chunk()
				if chunk.is_empty():
					break
				_received.append_array(chunk)
				if _received.size() > BODY_LIMIT:
					_finish(HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED)
					return
				_client.poll()
			if _client.get_status() != HTTPClient.STATUS_BODY:
				_finish(HTTPRequest.RESULT_SUCCESS)
				return
		_:
			_finish(HTTPRequest.RESULT_CONNECTION_ERROR)
			return
	if Time.get_ticks_msec() > _deadline:
		_finish(HTTPRequest.RESULT_TIMEOUT)

## A server that ends the connection after this answer says so in it.
func _note_headers() -> void:
	for header in _client.get_response_headers():
		var line := header.to_lower()
		if line.begins_with("connection:") and line.contains("close"):
			_close_after = true

func _finish(result: int) -> void:
	var done := _done
	var code := _client.get_response_code() if result == HTTPRequest.RESULT_SUCCESS else 0
	var body := _received
	pending = false
	_done = Callable()
	if result != HTTPRequest.RESULT_SUCCESS or _close_after:
		_client.close()
	if done.is_valid():
		done.call(result, code, body)
