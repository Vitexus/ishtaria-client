extends SceneTree
## The address a new install connects to: the server written into release_server.txt when a release is built, else the
## local development server. Run from a source checkout (res:// must be writable).

const MAIN := preload("res://scripts/main.gd")

var _failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(condition: bool, description: String) -> void:
	if not condition:
		_failures += 1
		push_error(description)

func _write(text: String) -> void:
	var file := FileAccess.open(MAIN.RELEASE_SERVER_FILE, FileAccess.WRITE)
	file.store_string(text)
	file.close()

func _run() -> void:
	# a release_server.txt left by a build is put back afterwards
	var kept := ""
	var had_file := FileAccess.file_exists(MAIN.RELEASE_SERVER_FILE)
	if had_file:
		kept = FileAccess.get_file_as_string(MAIN.RELEASE_SERVER_FILE)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(MAIN.RELEASE_SERVER_FILE))
	_check(MAIN.default_server_url() == MAIN.DEFAULT_SERVER_URL, "a source checkout (no release_server.txt) uses the local development server")
	_write("https://world.example/api\n")
	_check(MAIN.default_server_url() == "https://world.example/api", "the server of the release is the default, trailing newline dropped")
	_write("  https://world.example:7400/  ")
	_check(MAIN.default_server_url() == "https://world.example:7400", "spaces and a trailing slash are dropped")
	_write("world.example")
	_check(MAIN.default_server_url() == "http://world.example", "an address without a scheme is read as the other sources read it")
	_write("javascript:alert(1)")
	_check(MAIN.default_server_url() == MAIN.DEFAULT_SERVER_URL, "a malformed address falls back to the local development server")
	_write("")
	_check(MAIN.default_server_url() == MAIN.DEFAULT_SERVER_URL, "an empty file falls back to the local development server")
	# The ishtaria:// deep link of the web portal's Open the app button is another explicit source:
	# `?server=` behaves like `--server=` and only http(s) addresses survive the normalization.
	_check(MAIN.deep_link_server("ishtaria://play") == "", "a deep link without a server only opens the game")
	_check(MAIN.deep_link_server("ishtaria://play?server=https%3A%2F%2Fworld.example%2Fapi") == "https://world.example/api", "the percent-encoded server of a deep link is decoded")
	_check(MAIN.deep_link_server("ishtaria://play?server=https://world.example:7400") == "https://world.example:7400", "an unencoded server address is read as it is")
	_check(MAIN.deep_link_server("ishtaria://play?server=https%3A%2F%2Fworld.example%2Fapi&lang=cs") == "https://world.example/api", "other parameters of a deep link are ignored")
	_check(MAIN.deep_link_server("ishtaria://play?server=javascript%3Aalert%281%29") == "" and MAIN.deep_link_server("ishtaria://play?server=") == "", "a deep link cannot smuggle a non-http address")
	_check(MAIN.deep_link_server("ishtaria://") == "" and MAIN.deep_link_server("--server=https://world.example") == "" and MAIN.deep_link_server("https://world.example") == "", "nothing but an ishtaria:// link is a deep link")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(MAIN.RELEASE_SERVER_FILE))
	if had_file:
		_write(kept)
	if _failures > 0:
		quit(1)
		return
	print("default server checks passed")
	quit(0)
