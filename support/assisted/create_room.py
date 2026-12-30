"""Create a new room offline. Only transfer 'room' to the directory host."""
import hashlib
import os
import secrets
from pathlib import Path


def write_new(path, text):
    fd = os.open(path, os.O_WRONLY | os.O_EXCL | os.O_CREAT, 0o600)
    with os.fdopen(fd, "w", encoding="ascii") as stream:
        stream.write(text)


def main():
    if Path("room").exists() or Path("pair.txt").exists():
        raise SystemExit("Use an empty private directory. No credentials were changed.")
    code = secrets.token_urlsafe(32)
    token = hashlib.sha256(("localsend-room-v1|" + code).encode()).hexdigest()
    write_new("pair.txt", "LSP1:" + code)
    write_new("room", token)
    print("Keep pair.txt private. Deploy only the room file.")


if __name__ == "__main__":
    main()
