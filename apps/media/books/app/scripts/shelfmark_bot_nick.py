"""Let Shelfmark accept a file from an IRC bot that is on its fallback nick.

When a bot's nick is taken it reconnects as `Bsk-` or `Bsk_`, still answers
`!Bsk`, and Shelfmark ignores the file because the names differ. This runs as an
initContainer: it copies Shelfmark's IRC client out of the image, widens that one
check, and the result is mounted over the original.

The sender must still hold operator or voice status in the channel, so a stranger
who picks a similar nick stays blocked.
"""

import sys
from pathlib import Path

STRICT = "        if sender.casefold() not in normalized_allowed:\n"
WIDENED = """\
        on_fallback_nick = (
            sender in self.online_servers
            and sender.rstrip("-_`").casefold() in normalized_allowed
        )
        if sender.casefold() not in normalized_allowed and not on_fallback_nick:
"""


def widen(source: str) -> str:
    if source.count(STRICT) != 1:
        raise ValueError("Shelfmark's sender check has changed; update or remove this patch")
    return source.replace(STRICT, WIDENED)


def main(original: Path, patched: Path) -> None:
    source = original.read_text()
    try:
        source = widen(source)
        print("[shelfmark-bot-nick] fallback bot nicks accepted", flush=True)
    except ValueError as error:
        print(f"[shelfmark-bot-nick] ERROR: patch NOT applied: {error}", flush=True)
    patched.write_text(source)


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
