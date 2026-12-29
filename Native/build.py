#!/usr/bin/env python3
"""Build and locally sign PinchFrame for Apple silicon."""

import ctypes
import os
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path

DIRECTORY = Path(__file__).resolve().parent
APP = DIRECTORY / "PinchFrame.app"
BUNDLE_ID = "io.github.dihard.pinchframe"
RENAME_SWAP = 0x00000002
RENAME_EXCL = 0x00000004


def signing_identity() -> str:
    return os.environ.get("PINCHFRAME_SIGN_IDENTITY", "-")


def signing_requirement() -> str:
    certificate_hash = os.environ.get("PINCHFRAME_SIGN_CERT_HASH", "").strip()
    if certificate_hash:
        return f'=identifier "{BUNDLE_ID}" and certificate leaf = H"{certificate_hash}"'
    return f'=identifier "{BUNDLE_ID}"'


def install_bundle(staged: Path, output: Path, replacing: bool) -> None:
    # A swap never leaves the installed bundle half updated, even during a rebuild.
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
    rename.restype = ctypes.c_int
    if rename(
        os.fsencode(staged),
        os.fsencode(output),
        RENAME_SWAP if replacing else RENAME_EXCL,
    ):
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(output))


def build() -> None:
    if APP.exists():
        info = plistlib.loads((APP / "Contents" / "Info.plist").read_bytes())
        if APP.is_symlink() or info.get("CFBundleIdentifier") != BUNDLE_ID:
            raise ValueError(f"Expected the existing PinchFrame bundle at {APP}")

    identity = signing_identity()
    requirement = signing_requirement()
    with tempfile.TemporaryDirectory(
        prefix=".swift-build-", dir=DIRECTORY
    ) as temporary:
        build_directory = Path(temporary)
        subprocess.run(
            [
                "xcodebuild",
                "-project",
                DIRECTORY / "PinchFrame.xcodeproj",
                "-scheme",
                "PinchFrame",
                "-configuration",
                "Release",
                "-destination",
                "generic/platform=macOS",
                "-quiet",
                "-derivedDataPath",
                build_directory,
                f"CODE_SIGN_IDENTITY={identity}",
                "COMPILER_INDEX_STORE_ENABLE=NO",
                "build",
            ],
            check=True,
        )
        app = build_directory / "Build" / "Products" / "Release" / APP.name
        subprocess.run(
            [
                "codesign",
                "--verify",
                "--deep",
                "--strict",
                "-R",
                requirement,
                app,
            ],
            check=True,
        )
        install_bundle(app, APP, APP.exists())

    print(APP)


if __name__ == "__main__":
    try:
        build()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
