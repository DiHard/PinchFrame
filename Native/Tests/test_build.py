"""The real filesystem swap must happen only after the external signer succeeds."""

import plistlib
import subprocess
from pathlib import Path

import pytest

from Native import build as installer


@pytest.fixture
def output(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    app = tmp_path / installer.APP.name
    monkeypatch.setattr(installer, "DIRECTORY", tmp_path)
    monkeypatch.setattr(installer, "APP", app)
    monkeypatch.delenv("PINCHFRAME_SIGN_IDENTITY", raising=False)
    monkeypatch.delenv("PINCHFRAME_SIGN_CERT_HASH", raising=False)
    return app


def write_app(path: Path, identifier: str, version: str) -> None:
    contents = path / "Contents"
    contents.mkdir(parents=True)
    info = {"CFBundleIdentifier": identifier, "CFBundleVersion": version}
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))


@pytest.mark.parametrize("rejected", ["--sign", "--verify"])
@pytest.mark.parametrize("existing", [True, False], ids=["upgrade", "first-install"])
def test_signature_failure_and_retry(
    output: Path, monkeypatch: pytest.MonkeyPatch, existing: bool, rejected: str
) -> None:
    if existing:
        write_app(output, installer.BUNDLE_ID, "old")
    info = output / "Contents" / "Info.plist"
    original = info.read_bytes() if existing else None
    reject = True

    def assert_unchanged() -> None:
        if original is None:
            assert not output.exists()
        else:
            assert info.read_bytes() == original

    def execute(args: list[str | Path], *, check: bool) -> None:
        assert check
        if args[0] == "xcodebuild":
            root = Path(args[args.index("-derivedDataPath") + 1])
            staged = root / "Build" / "Products" / "Release" / output.name
            write_app(staged, installer.BUNDLE_ID, "new")
            return
        assert_unchanged()
        if reject and rejected in args:
            raise subprocess.CalledProcessError(1, args)
        signature = Path(args[-1]) / "Contents" / "signature"
        if "--sign" in args:
            assert args[:4] == ["codesign", "--force", "--sign", "-"]
            signature.touch()
        else:
            assert args[:5] == ["codesign", "--verify", "--deep", "--strict", "-R"]
            assert args[5] == f'=identifier "{installer.BUNDLE_ID}"'
            assert signature.is_file()

    monkeypatch.setattr(subprocess, "run", execute)
    with pytest.raises(subprocess.CalledProcessError):
        installer.build()
    assert_unchanged()
    assert not list(output.parent.glob(".swift-build-*"))
    reject = False
    installer.build()
    assert plistlib.loads(info.read_bytes())["CFBundleVersion"] == "new"
    assert not list(output.parent.glob(".swift-build-*"))


def test_custom_signing_identity_and_certificate_hash(
    output: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("PINCHFRAME_SIGN_IDENTITY", "PinchFrame Local Signing")
    monkeypatch.setenv(
        "PINCHFRAME_SIGN_CERT_HASH", "0123456789abcdef0123456789abcdef01234567"
    )
    expected_requirement = (
        f'=identifier "{installer.BUNDLE_ID}" and certificate leaf = '
        'H"0123456789abcdef0123456789abcdef01234567"'
    )

    def execute(args: list[str | Path], *, check: bool) -> None:
        assert check
        if args[0] == "xcodebuild":
            root = Path(args[args.index("-derivedDataPath") + 1])
            staged = root / "Build" / "Products" / "Release" / output.name
            write_app(staged, installer.BUNDLE_ID, "signed")
        elif "--sign" in args:
            assert args[args.index("--sign") + 1] == "PinchFrame Local Signing"
            entitlements = Path(args[args.index("--entitlements") + 1])
            assert plistlib.loads(entitlements.read_bytes()) == {
                "com.apple.security.device.audio-input": True
            }
        else:
            assert args[5] == expected_requirement

    monkeypatch.setattr(subprocess, "run", execute)
    installer.build()
    info = output / "Contents" / "Info.plist"
    assert plistlib.loads(info.read_bytes())["CFBundleVersion"] == "signed"


def test_rejects_another_application(output: Path) -> None:
    write_app(output, "example.unknown", "original")
    with pytest.raises(ValueError, match="Expected the existing"):
        installer.build()
    assert (output / "Contents" / "Info.plist").is_file()


def test_rejects_link_even_if_identifier_matches(output: Path) -> None:
    target = output.with_name("another.app")
    write_app(target, installer.BUNDLE_ID, "original")
    output.symlink_to(target, target_is_directory=True)
    with pytest.raises(ValueError, match="Expected the existing"):
        installer.build()
    assert output.is_symlink()
    info = target / "Contents" / "Info.plist"
    assert plistlib.loads(info.read_bytes())["CFBundleVersion"] == "original"


def test_exclusive_install_never_overwrites(output: Path) -> None:
    staged = output.with_name("staged")
    staged.mkdir()
    installer.install_bundle(staged, output, replacing=False)
    assert output.is_dir()
    staged.mkdir()
    with pytest.raises(FileExistsError):
        installer.install_bundle(staged, output, replacing=False)
    assert staged.is_dir()
