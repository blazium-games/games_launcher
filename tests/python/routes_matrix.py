"""Every way into the launcher, as data, so a test can hold the surfaces to the same rules.

Surfaces: the window (ui), the localhost MCP tools (mcp), blazium:// links (uri) and the blazium-cli
commands that reach the launcher (cli). A capability is one thing a person can do; the table says which
surfaces offer it. `confirm` means a window the person must accept comes first, so no surface spends money,
sends chat or changes friends on its own.
"""

from __future__ import annotations

# blazium:// hosts the launcher accepts. `page` is what opens; `account` is True when a signed-out person is
# sent to sign in first; `confirm` is True when the link only opens a confirm or a page, never the action.
URI_ROUTES = {
    "launcher": {"page": "focus", "account": False, "confirm": False},
    "library": {"page": "library", "account": True, "confirm": False},
    "wallet": {"page": "wallet", "account": True, "confirm": False},
    "friends": {"page": "friends window", "account": True, "confirm": False},
    "profile": {"page": "profile", "account": True, "confirm": False},
    "game": {"page": "listing", "account": True, "confirm": False},
    "listing": {"page": "listing", "account": True, "confirm": False},
    "buy": {"page": "checkout page", "account": True, "confirm": True},
    "play": {"page": "play card", "account": True, "confirm": False},
    "review": {"page": "review page", "account": True, "confirm": False},
    "bug": {"page": "bug page", "account": True, "confirm": False},
    "install": {"page": "install prompt", "account": True, "confirm": True},
    "search": {"page": "search", "account": True, "confirm": False},
    "redeem": {"page": "redeem page", "account": True, "confirm": True},
    "user": {"page": "user page", "account": True, "confirm": False},
    "chat": {"page": "chat window", "account": True, "confirm": False},
}

# Every MCP tool. `public` tools answer without an account. `confirm` tools put a window in front of the
# person and do nothing until it is accepted.
MCP_TOOLS = {
    "sign_in": {"public": True, "confirm": False},
    "session": {"public": True, "confirm": False},
    "sign_out": {"public": True, "confirm": False},
    "search": {"public": True, "confirm": False},
    "open_listing": {"public": True, "confirm": False},
    "library": {"public": False, "confirm": False},
    "install": {"public": False, "confirm": False},
    "uninstall": {"public": True, "confirm": True},
    "launch": {"public": False, "confirm": False},
    "game_status": {"public": True, "confirm": False},
    "quote": {"public": False, "confirm": False},
    "purchase": {"public": False, "confirm": True},
    "top_up_link": {"public": False, "confirm": True},
    "redeem": {"public": False, "confirm": True},
    "review": {"public": False, "confirm": False},
    "bug_report": {"public": False, "confirm": False},
    "friends": {"public": False, "confirm": False},
    "friends_playing": {"public": False, "confirm": False},
    "friend_request": {"public": False, "confirm": True},
    "friend_respond": {"public": False, "confirm": True},
    "unfriend": {"public": False, "confirm": True},
    "open_friends": {"public": False, "confirm": False},
    "open_chat": {"public": False, "confirm": False},
    "send_message": {"public": False, "confirm": True},
    "invite": {"public": False, "confirm": True},
    "join_channel": {"public": False, "confirm": False},
    "cli_status": {"public": True, "confirm": False},
    "launcher_state": {"public": True, "confirm": False},
    "chat_state": {"public": False, "confirm": False},
    "uri_check": {"public": True, "confirm": False},
}

# blazium-cli commands the launcher or a link relies on.
CLI_COMMANDS = {
    "handle-uri": "hands a blazium:// link to the running launcher, starting it when needed",
    "update check": "reads the CDN catalog for launcher, cli and crash reporter",
    "update apply": "downloads, verifies the SHA-256 and installs one product",
    "--version": "prints `blazium-cli version X`",
}

# One row per thing a person can do. None means that surface does not offer it, on purpose.
CAPABILITIES = {
    "sign in": {"ui": "login page", "mcp": "sign_in", "uri": None, "cli": None},
    "sign out": {"ui": "profile page", "mcp": "sign_out", "uri": None, "cli": None},
    "search the store": {"ui": "search", "mcp": "search", "uri": "search", "cli": None},
    "open a game page": {"ui": "listing", "mcp": "open_listing", "uri": "game", "cli": None},
    "see my library": {"ui": "library", "mcp": "library", "uri": "library", "cli": None},
    "install a game": {"ui": "install prompt", "mcp": "install", "uri": "install", "cli": None},
    "uninstall a game": {"ui": "library", "mcp": "uninstall", "uri": None, "cli": None},
    "play a game": {"ui": "play card", "mcp": "launch", "uri": "play", "cli": None},
    "buy a game": {"ui": "checkout page", "mcp": "purchase", "uri": "buy", "cli": None},
    "add funds": {"ui": "wallet", "mcp": "top_up_link", "uri": "wallet", "cli": None},
    "redeem a key": {"ui": "redeem page", "mcp": "redeem", "uri": "redeem", "cli": None},
    "write a review": {"ui": "review page", "mcp": "review", "uri": "review", "cli": None},
    "report a bug": {"ui": "bug page", "mcp": "bug_report", "uri": "bug", "cli": None},
    "friends list": {"ui": "friends window", "mcp": "friends", "uri": "friends", "cli": None},
    "send a friend request": {"ui": "friends window", "mcp": "friend_request", "uri": None, "cli": None},
    "answer a friend request": {"ui": "friends window", "mcp": "friend_respond", "uri": None, "cli": None},
    "remove a friend": {"ui": "friends window", "mcp": "unfriend", "uri": None, "cli": None},
    "chat": {"ui": "chat window", "mcp": "send_message", "uri": "chat", "cli": None},
    "invite a friend": {"ui": "chat window", "mcp": "invite", "uri": None, "cli": None},
    "command line tools": {"ui": "profile page", "mcp": "cli_status", "uri": None, "cli": "--version"},
    "launcher updates": {"ui": "profile page", "mcp": None, "uri": None, "cli": "update apply"},
    "open a link from a browser": {"ui": None, "mcp": None, "uri": "launcher", "cli": "handle-uri"},
    "inspect launcher state": {"ui": None, "mcp": "launcher_state", "uri": None, "cli": None},
    "inspect chat state": {"ui": "chat window", "mcp": "chat_state", "uri": None, "cli": None},
    "validate a link": {"ui": None, "mcp": "uri_check", "uri": None, "cli": None},
}
