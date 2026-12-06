extends RefCounted
## Port for the single-instance listener. The test-only environment override is honored only when it is a
## valid unprivileged port. Kept apart from single_instance.gd so tests can load it without autoloads.

const DEFAULT_PORT := 39219
const PORT_ENV := "BLAZIUM_TEST_SINGLE_INSTANCE_PORT"


static func port_from_env(raw: String) -> int:
	var text := raw.strip_edges()
	if not text.is_valid_int():
		return DEFAULT_PORT
	var value := int(text)
	if value < 1024 or value > 65535:
		return DEFAULT_PORT
	return value
