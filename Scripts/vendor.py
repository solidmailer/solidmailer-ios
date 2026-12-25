"""Reproduce the local Swift package from a pinned, initialized Git checkout."""
from io import BytesIO
from pathlib import Path
import re
from subprocess import check_output
import sys
import tarfile

upstream = Path(sys.argv[1])
output = Path(sys.argv[2])
revision = "95e1f698e0c9f5e4619640d74245775af1ae3f49"
if output.exists():
    sys.exit("Specify a new, empty destination for the source snapshot")


def git(path, *args):
    return check_output(["git", "-C", upstream / path, *args])


def collect(path, rev, files, include=lambda name: True):
    if git(path, "rev-parse", "HEAD").decode().strip() != rev:
        sys.exit(f"Unexpected revision in {path}")
    archive = git(path, "archive", rev, "--", *files)
    with tarfile.open(fileobj=BytesIO(archive)) as entries:
        for entry in entries:
            if not entry.isfile() or not include(entry.name):
                continue
            target = output / path / entry.name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(entries.extractfile(entry).read())


def module(parent, path, files, include=lambda name: True):
    submodule = git(parent, "rev-parse", "HEAD:"+path).decode().strip()
    collect(parent / path, submodule, files, include)


root = Path(".")
collect(root, revision, ["LICENSE", "Package.swift", "build-spm", "src/MailCore.h",
                         "src/async", "src/core", "src/objc"], lambda name: not name.endswith(".py"))
manifest = (output / "Package.swift").read_text()
references = set(re.findall(r'"(deps/[^"]+)"', manifest))
module(root, "deps/ctemplate", ["COPYING", "AUTHORS", "src"],
       lambda n: not n.startswith("src/") or n.endswith(".h") or "deps/ctemplate/"+n in references)
module(root, "deps/tidy-html5", ["license.html", "src", "include"])
module(root, "deps/libetpan", ["COPYRIGHT", "AUTHORS", "build-spm", "src", "include"],
       lambda n: n.endswith((".h", ".c", ".m", ".cpp", "LICENSE", "COPYRIGHT", "AUTHORS", "modulemap", "include/Makefile.am")))
module(Path("deps/libetpan"), "dependencies/submodules/json-c", ["."],
       lambda n: "/" not in n and (n.endswith(".h") or n in ["COPYING", "AUTHORS"] or
           "deps/libetpan/dependencies/submodules/json-c/"+n in references))
for name in references:
    if name.endswith((".cc", ".c", ".m", ".cpp")) and not (output/name).is_file():
        sys.exit(f"Missing dependency {name}")

# The Apple Swift package ships libetpan without Cyrus SASL. Its SASL-only
# entry point always returns NOT_IMPLEMENTED. Use libetpan's built-in PLAIN
# and LOGIN dispatcher for password sessions after MailCore has verified TLS.
path = output / "src/core/smtp/MCSMTPSession.cpp"
smtp = path.read_text()
anchor = "    switch (correctedAuthType) {"
if smtp.count(anchor) != 1:
    raise SystemExit("Check SMTP authentication in the pinned MailCore2 source")
smtp = smtp.replace(anchor, """    if (correctedAuthType != AuthTypeXOAuth2 && correctedAuthType != AuthTypeXOAuth2Outlook) {
        r = mailsmtp_auth(mSmtp, MCUTF8(mUsername), MCUTF8(mPassword));
    } else switch (correctedAuthType) {""")
path.write_text(smtp)
