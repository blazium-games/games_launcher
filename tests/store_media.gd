extends SceneTree
## Pictures, screenshots and the game facts. Everything here is offline: pictures are made in
## memory, and the page pieces are built from fixture documents.

const StoreInfo := preload("res://scripts/store_info.gd")

var _failed := false


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _picture(width: int, height: int) -> Image:
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.7, 0.2, 0.9, 1.0))
	return image


func _run() -> void:
	var roster := preload("res://scripts/jam_roster.gd")
	var item := {"name": "Studio", "pitch": "A fantasy game", "detail": "Prototype", "links": []}
	var data := {"version": 1, "slug": roster.SLUG, "updated": "Today", "intro": ["a", "b", "c", "d"], "creators": [item]}
	check(roster.valid(data), "read a published creator snapshot")
	var reader := roster.new()
	root.add_child(reader)
	reader.populate(data)
	var jam_links: Array = []
	reader.follow.connect(func(label: String, url: String) -> void: jam_links.append([label, url]))
	for child in reader.find_children("*", "Button", true, false):
		if child.text in ["Open live tracker", "Watch Randolph", "Send a correction"]:
			child.pressed.emit()
	check(jam_links == [
		["the live tracker", roster.ARTICLE + "#jam-tracker"],
		["Randolph’s Twitch channel", "https://www.twitch.tv/blazikin_dev"],
		["the article comments", roster.ARTICLE + "#comments"],
	], "give the host a destination for its Open prompt and keep the article links")
	reader._filter("FANTASY")
	check(reader._matches.size() == 1, "search by pitch")
	reader._filter("absent")
	check(reader._matches.is_empty(), "no results")
	reader.free()
	data.slug = "other"
	check(not roster.valid(data), "refuse another article")
	var images: Node = root.get_node("Images")
	var external: Node = root.get_node("External")

	# Only the store's own https hosts are ever fetched.
	check(images.allowed_url("https://cdn.blazium.online/platform/games/a/b.png"), "the CDN is allowed")
	check(images.allowed_url("https://blazium.games/x.png"), "the site is allowed")
	check(not images.allowed_url("http://cdn.blazium.online/a.png"), "plain http is refused")
	check(not images.allowed_url("https://example.com/a.png"), "another site is refused")
	check(not images.allowed_url("https://cdn.blazium.online.evil.example/a.png"), "a look-alike host is refused")
	check(not images.allowed_url("https://user@cdn.blazium.online/a.png"), "a link with credentials is refused")
	check(not images.allowed_url("https://127.0.0.1/a.png"), "an address is refused")
	check(not images.allowed_url("https://cdn.blazium.online:8443/a.png"), "a port is refused")
	check(not images.allowed_url(""), "an empty link is refused")

	# One file per picture, whatever the signed query says.
	check(images.cache_key("https://cdn.blazium.online/a.png?sig=1") == images.cache_key("https://cdn.blazium.online/a.png?sig=2"), "a signed link keeps one cache file")
	check(images.cache_key("https://cdn.blazium.online/a.png") != images.cache_key("https://cdn.blazium.online/b.png"), "two pictures do not share a cache file")

	# Real pictures decode; anything else does not.
	var png := _picture(64, 36).save_png_to_buffer()
	check(images.sniff(png) == "png" and images.decode(png) != null, "a PNG decodes")
	var jpg := _picture(64, 36).save_jpg_to_buffer(0.8)
	check(images.sniff(jpg) == "jpg" and images.decode(jpg) != null, "a JPEG decodes")
	var webp := _picture(64, 36).save_webp_to_buffer(true)
	check(images.sniff(webp) == "webp" and images.decode(webp) != null, "a WebP decodes")
	check(images.decode(PackedByteArray()) == null, "no bytes is not a picture")
	check(images.decode("<html>not a picture</html>".to_utf8_buffer()) == null, "a web page is not a picture")
	check(images.decode(png.slice(0, 20)) == null, "a cut-off PNG is not a picture")
	check(images.decode(PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0, 1, 2, 3])) == null, "a bad PNG body is not a picture")
	check(images.decode(_picture(images.MAX_SIDE + 1, 1).save_png_to_buffer()) == null, "a huge picture is refused")
	var big: Image = images.decode(_picture(3000, 1500).save_png_to_buffer())
	check(big != null and big.get_width() == images.SHOW_SIDE and big.get_height() == 800, "a wide picture is shrunk to a sane size, keeping its shape")

	# A bad link or a bad picture gives null and never an error.
	var seen := {"called": false, "texture": "unset"}
	images.fetch("https://example.com/a.png", func (texture: Texture2D) -> void:
		seen["called"] = true
		seen["texture"] = texture
	)
	await process_frame
	await process_frame
	check(bool(seen["called"]) and seen["texture"] == null, "a refused link answers null")

	# The disk cache keeps a limit.
	DirAccess.make_dir_recursive_absolute(images.CACHE_DIR)
	for i in images.MAX_CACHE_FILES + 5:
		var file := FileAccess.open("%s/test_%03d.img" % [images.CACHE_DIR, i], FileAccess.WRITE)
		file.store_8(1)
		file.close()
	check(images.prune_cache() >= 5, "the cache drops its oldest files")
	var left := 0
	for name in DirAccess.get_files_at(images.CACHE_DIR):
		if name.begins_with("test_"):
			left += 1
			DirAccess.remove_absolute("%s/%s" % [images.CACHE_DIR, name])
	check(left <= images.MAX_CACHE_FILES, "no more than the limit stays")

	# Public store documents only.
	var answered := {"v": "unset"}
	images.public_json("/api/v1/private/library", func (doc: Dictionary) -> void:
		answered["v"] = doc
	)
	await process_frame
	await process_frame
	check(answered["v"] is Dictionary and (answered["v"] as Dictionary).is_empty(), "a private path is never fetched without an account")

	# The facts a person decides on.
	var details := {
		"platforms": [{"os": "windows", "arch": "x86_64"}, {"os": "web", "arch": "wasm32"}],
		"players_min": 1, "players_max": 4, "net": "online", "session_bucket": "30m",
		"reviews": {"count": 4, "enjoyed": 3},
		"status": "prototype",
		"taxonomy": {"genres": ["rpg", "strategy"], "tags": ["co-op", "pixel_art"], "ai_uses": ["art", "code"], "content_warnings": ["violence"]},
		"adult": false,
		"similar": [{"uid": "u1", "name": "Other"}, {"name": "no uid"}],
	}
	var facts := StoreInfo.facts(details)
	var map := {}
	for row in facts:
		map[row[0]] = row[1]
	check(map.get("Plays on", "") == "Windows, In your browser", "platforms read plainly")
	check(map.get("Players", "") == "1 to 4 players, online", "players read plainly")
	check(map.get("A session lasts", "") == "about 30 minutes", "session length reads plainly")
	check(map.get("Genre", "") == "rpg, strategy", "genres are listed")
	check(map.get("Players say", "") == "75% enjoyed it (4 reviews)", "the rating is a percent with its size")
	check(map.get("Stage", "") == "Prototype", "the stage is capitalised")
	check(map.get("Made with AI help", "") == "art, code", "AI use is disclosed")
	check(map.get("Content notes", "") == "violence", "content notes are shown")
	check(StoreInfo.tags(details) == ["co-op", "pixel art"], "tags lose underscores")
	check(StoreInfo.similar(details).size() == 1, "similar games without an id are dropped")
	check(StoreInfo.rating_text({"reviews": {"count": 0}}) == "No reviews yet", "no reviews says so")
	check(StoreInfo.facts({}).is_empty(), "an empty document gives no rows")
	check(StoreInfo.players_text({"players_min": 1, "players_max": 1}) == "1 player", "one player is singular")
	var adult_facts := StoreInfo.facts({"adult": true})
	check(adult_facts.size() == 1 and str(adult_facts[0][1]) == "adults only", "an adult game says so")

	# Pictures from either document shape; links only when https.
	var overview := {"asset": {"cover_image": "https://cdn.blazium.online/c.png", "thumbnail": "https://cdn.blazium.online/t.png"}, "images": [{"image": "https://cdn.blazium.online/1.png"}, {"image": "http://insecure.example/2.png"}, {"image": "https://cdn.blazium.online/1.png"}]}
	check(StoreInfo.cover_url(overview) == "https://cdn.blazium.online/c.png", "the cover comes from the asset")
	check(StoreInfo.thumb_url(overview) == "https://cdn.blazium.online/t.png", "the thumbnail comes from the asset")
	check(StoreInfo.gallery(overview) == ["https://cdn.blazium.online/1.png"], "the gallery drops duplicates and plain http")
	check(StoreInfo.gallery({"gallery": ["https://cdn.blazium.online/a.png", "https://cdn.blazium.online/b.png"]}).size() == 2, "a plain gallery list works")
	check(StoreInfo.thumb_url({"thumbnail": "https://cdn.blazium.online/t.png"}) == "https://cdn.blazium.online/t.png", "a shelf row gives its thumbnail")
	check(StoreInfo.thumb_url({}) == "" and StoreInfo.gallery({}).is_empty(), "no pictures give nothing")
	var many := []
	for i in 40:
		many.append("https://cdn.blazium.online/%d.png" % i)
	check(StoreInfo.gallery({"gallery": many}).size() == StoreInfo.MAX_GALLERY, "a huge gallery is capped")
	check(StoreInfo.trailer_url({"press": {"trailer_url": "https://youtu.be/abc"}}) == "https://youtu.be/abc", "the trailer link is read")
	check(StoreInfo.trailer_url({"press": {"trailer_url": "javascript:alert(1)"}}) == "", "a script link is not a trailer")
	check(StoreInfo.trailer_url({"press": {"trailer_url": "http://youtu.be/abc"}}) == "", "a plain http trailer is refused")
	var links := StoreInfo.links({"store_links": [{"store": "steam", "url": "https://store.steampowered.com/app/1"}, {"store": "bad", "url": "ftp://x"}]}, {"press": {"website_url": "https://example.com"}})
	check(links.size() == 2 and str(links[0]["label"]) == "Website" and str(links[1]["label"]) == "Steam", "links keep only https, with plain labels")

	# Links from a listing open only as plain https.
	check(external.plain_https("https://youtu.be/abc"), "a trailer host is a plain https link")
	check(not external.plain_https("http://youtu.be/abc"), "http is not")
	check(not external.plain_https("javascript:alert(1)"), "a script is not")
	check(not external.plain_https("https://user:pw@example.com/"), "credentials are not")
	check(not external.plain_https("https://localhost/"), "a bare host name is not")
	check(not external.plain_https("https://example.com/a b"), "a space is not")
	check(external.host_of("https://www.youtube.com/watch?v=1") == "www.youtube.com", "the confirm shows the host")

	# The page pieces build from fixtures and keep their placeholders when pictures are missing.
	var script: Script = load("res://scripts/main.gd")
	var main: Control = script.new()
	root.add_child(main)
	await process_frame
	var strip: Control = main._gallery_strip(["https://example.com/1.png", "https://example.com/2.png"])
	root.add_child(strip)
	await process_frame
	check(strip.find_child("Shot0", true, false) != null and strip.find_child("Shot1", true, false) != null, "every screenshot has a thumbnail")
	check(strip.find_child("Shot0", true, false).find_child("CoverImage", true, false) == null, "a picture that did not load leaves the placeholder")
	var facts_slot := VBoxContainer.new()
	root.add_child(facts_slot)
	main._fill_facts(facts_slot, details)
	check(facts_slot.get_child_count() >= 3, "facts, tags and similar games are drawn")
	var links_slot := VBoxContainer.new()
	root.add_child(links_slot)
	main._fill_links(links_slot, {}, {"press": {"trailer_url": "https://youtu.be/abc"}})
	check(links_slot.find_child("WatchTrailer", true, false) != null, "a trailer link gets a Watch trailer button")
	var none_slot := VBoxContainer.new()
	root.add_child(none_slot)
	main._fill_links(none_slot, {}, {})
	check(none_slot.get_child_count() == 0, "no links draw nothing")

	# A cover paints a real picture over the gradient and hides the letter.
	var brand: Script = load("res://scripts/brand.gd")
	var cover: Control = brand.cover("Harbor", 100)
	root.add_child(cover)
	brand.show_cover_image(cover, ImageTexture.create_from_image(_picture(160, 90)))
	check(cover.get_node_or_null("CoverImage") != null, "the picture is shown on the cover")
	var letter_hidden := true
	for child in cover.get_children():
		if child is Label and (child as Label).visible:
			letter_hidden = false
	check(letter_hidden, "the placeholder letter is hidden behind a real picture")

	check(StoreInfo.play_time_text(0) == "" and StoreInfo.play_time_text(59) == "", "under a minute shows nothing")
	check(StoreInfo.play_time_text(600) == "Played 10 min", "minutes")
	check(StoreInfo.play_time_text(3600) == "Played 1 h", "whole hours")
	check(StoreInfo.play_time_text(12000) == "Played 3 h 20 min", "hours and minutes")

	check(StoreInfo.bytes_text(500) == "500 B" and StoreInfo.bytes_text(2048) == "2 KB", "small sizes stay whole")
	check(StoreInfo.bytes_text(48 * 1024 * 1024) == "48.0 MB", "megabytes get a decimal")
	check(StoreInfo.bytes_text(3 * 1024 * 1024 * 1024) == "3.00 GB", "gigabytes")

	if _failed:
		quit(1)
		return
	print("store media ok")
	quit(0)
