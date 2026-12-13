extends SceneTree

const STORE := preload("res://scripts/credential_store.gd")

func _initialize() -> void:
	var failures := 0
	if not STORE.available():
		if STORE.lookup("https://example.org", "tester") != "" or STORE.store("https://example.org", "tester", "s3cret pass"):
			failures += 1
			push_error("Nothing is remembered without a keyring")
		print("secret-tool is missing: nothing is remembered")
		quit(1 if failures > 0 else 0)
		return
	var server := "https://example.org"
	STORE.forget(server, "tester")
	if STORE.lookup(server, "tester") != "":
		failures += 1
		push_error("Nothing is remembered at first")
	if not STORE.store(server, "tester", "s3cret pass"):
		failures += 1
		push_error("Password is stored")
	if STORE.lookup(server, "tester") != "s3cret pass":
		failures += 1
		push_error("Stored password is returned unchanged")
	STORE.forget(server, "tester")
	if STORE.lookup(server, "tester") != "":
		failures += 1
		push_error("Forgotten password is gone")
	print("Credential store: ", failures, " failures")
	quit(1 if failures > 0 else 0)
