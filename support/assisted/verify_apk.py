"""Check the release APK itself, including Flutter's native startup path."""
import argparse
import re
import zipfile
from pathlib import Path


def verify(apk):
    with zipfile.ZipFile(apk) as package:
        dex = b"".join(package.read(path) for path in package.namelist()
                       if re.fullmatch(r"classes[0-9]*\.dex", path))
        required = [
            b"Lio/flutter/plugins/GeneratedPluginRegistrant;",
            b"registerWith",
            b"dev.flutter.pigeon.shared_preferences_android.SharedPreferencesApi.getAll",
            b"Error registering plugin shared_preferences_android,",
        ]
        missing = [name.decode() for name in required if name not in dex]
        for lib in ("libflutter.so", "libapp.so", "librust_lib_localsend_app.so"):
            path = "lib/arm64-v8a/" + lib
            if path not in package.namelist() or package.getinfo(path).file_size == 0:
                missing.append(path)
        if missing:
            raise ValueError("Missing startup components: " + ", ".join(missing))
        print("Flutter registrant, Android preferences channel and ARM64 runtime present.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("apk", type=Path)
    try:
        verify(parser.parse_args().apk)
    except ValueError as exc:
        parser.error(str(exc))
