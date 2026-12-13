extends RefCounted
## Remembers a player's password in the system keyring (libsecret, through `secret-tool`), never in
## `user://client.cfg`. The desktop client keeps the last password and offers it on sign-in; the
## browser client never remembers one, so it asks for the password at every launch. Without
## `secret-tool` nothing is stored and `available()` is false. One entry per server address and nickname.

const TOOL := "secret-tool"

static var _available := -1

## Only a desktop build may use the system keyring: a browser tab must ask again at every launch.
static func can_remember() -> bool:
	return not OS.has_feature("web") and OS.get_name() == "Linux"

static func available() -> bool:
	if _available < 0:
		var output := []
		_available = 1 if can_remember() and OS.execute("which", [TOOL], output) == OK else 0
	return _available == 1

static func _attributes(server: String, nickname: String) -> PackedStringArray:
	return PackedStringArray(["service", "ishtaria", "server", server, "user", nickname])

static func _valid(server: String, nickname: String) -> bool:
	return available() and not server.is_empty() and not nickname.is_empty()

## The stored password, or "" when there is none.
static func lookup(server: String, nickname: String) -> String:
	if not _valid(server, nickname):
		return ""
	var output := []
	var args := PackedStringArray(["lookup"]) + _attributes(server, nickname)
	if OS.execute(TOOL, args, output) != OK or output.is_empty():
		return ""
	return String(output[0])

## Stores the password (given on standard input, so it never shows in a process list). True when it was saved.
static func store(server: String, nickname: String, password: String) -> bool:
	if not _valid(server, nickname) or password.is_empty():
		return false
	var args := PackedStringArray(["store", "--label=Ishtaria " + nickname]) + _attributes(server, nickname)
	var process := OS.execute_with_pipe(TOOL, args, false)
	if process.is_empty():
		return false
	var pipe: FileAccess = process.stdio
	pipe.store_string(password)
	pipe.close()
	var pid: int = process.pid
	for _wait in 200:
		if not OS.is_process_running(pid):
			return OS.get_process_exit_code(pid) == 0
		OS.delay_msec(10)
	OS.kill(pid)
	return false

static func forget(server: String, nickname: String) -> void:
	if _valid(server, nickname):
		var output := []
		OS.execute(TOOL, PackedStringArray(["clear"]) + _attributes(server, nickname), output)
