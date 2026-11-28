import argparse
import plistlib
from pathlib import Path
from stat import S_IFDIR, S_IFREG
from tempfile import NamedTemporaryFile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


def package_ipa(bundle, destination):
    with (bundle / "Info.plist").open("rb") as info_file:
        executable = bundle / plistlib.load(info_file)["CFBundleExecutable"]
    if not executable.is_file():
        raise FileNotFoundError(executable)

    # Set Unix permissions explicitly because the source can reside on a Windows mount.
    with NamedTemporaryFile(dir=destination.parent, delete=False) as temp_file:
        temporary_path = Path(temp_file.name)
    try:
        with ZipFile(temporary_path, "w", compression=ZIP_DEFLATED) as archive:
            for directory in ("Payload/", f"Payload/{bundle.name}/"):
                entry = ZipInfo(directory)
                entry.create_system = 3  # Unix
                entry.external_attr = ((S_IFDIR | 0o755) << 16) | 0x10
                archive.writestr(entry, b"")
            for file in sorted(bundle.rglob("*")):
                if file.is_file():
                    relative_path = file.relative_to(bundle.parent).as_posix()
                    entry = ZipInfo(f"Payload/{relative_path}")
                    entry.create_system = 3  # Unix
                    permissions = 0o755 if file == executable else 0o644
                    entry.external_attr = (S_IFREG | permissions) << 16
                    archive.writestr(entry, file.read_bytes(), compress_type=ZIP_DEFLATED)
        temporary_path.replace(destination)
    finally:
        temporary_path.unlink(missing_ok=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Package the staged reMTA app as an IPA.")
    parser.add_argument("bundle", type=Path)
    parser.add_argument("destination", type=Path)
    arguments = parser.parse_args()
    package_ipa(arguments.bundle, arguments.destination)
