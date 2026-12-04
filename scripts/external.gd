extends Node
## Opens a URL only when the scheme and host are ones the service is allowed to hand out.


func open(url: String) -> bool:
	if not allowed(url):
		return false
	OS.shell_open(url)
	return true


## A link taken from a game's listing (a trailer, a website, another store). Only https to a plain
## host name, and only after the person has confirmed it; the host is what they confirm.
func plain_https(url: String) -> bool:
	var text := url.strip_edges()
	if not text.begins_with("https://") or text.length() >= 2048 or text.contains("\n") or text.contains(" "):
		return false
	var host := _host(text)
	return not host.is_empty() and not host.contains("@") and not host.begins_with("[") and host.contains(".") and text.trim_prefix("https://").split("/")[0].find("@") < 0


func open_confirmed(url: String) -> bool:
	if not plain_https(url):
		return false
	OS.shell_open(url.strip_edges())
	return true


func host_of(url: String) -> String:
	return _host(url.strip_edges())


func allowed(url: String) -> bool:
	var text := url.strip_edges()
	if text.begins_with("blazium://") and text.length() < 2048 and not text.contains("\n"):
		return true
	if not text.begins_with("https://"):
		return false
	var host := _host(text)
	if host.is_empty() or host.contains("@") or host.begins_with("["):
		return false
	# login.blazium.online is the sign-in service's own page, used when the site address is not set.
	return host == "blazium.games" or host.ends_with(".blazium.games") or host == "blazium.app" or host.ends_with(".blazium.app") or host == "checkout.stripe.com" or host == "login.blazium.online"


func _host(url: String) -> String:
	var rest := url.trim_prefix("https://")
	var host := rest.split("/")[0].split("?")[0].split("#")[0].to_lower()
	return host.split(":")[0]
