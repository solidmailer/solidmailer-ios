#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .deps
mc=.deps/MailCore2
revision=95e1f698e0c9f5e4619640d74245775af1ae3f49
if [[ ! -d "$mc/.git" ]]; then
    git init -q "$mc"
    git -C "$mc" remote add origin https://github.com/MailCore/mailcore2.git
fi
if [[ $(git -C "$mc" rev-parse --verify HEAD 2>/dev/null || true) != "$revision" ]]; then
    git -C "$mc" fetch --no-tags --depth=1 origin "$revision"
    git -C "$mc" checkout --detach "$revision"
fi
# Only these pinned source dependencies are needed for Apple's SDKs.
git -C "$mc" submodule update --init --depth 1 --jobs 3 deps/ctemplate deps/tidy-html5 deps/libetpan
git -C "$mc/deps/libetpan" submodule update --init --depth 1 dependencies/submodules/json-c
# Root-path targets otherwise pull MailCore's example macOS XIB into iOS builds.
# Generate the same local-only manifest fix on every bootstrap.
python3 - <<'FIX'
from pathlib import Path
from subprocess import check_output
folder = Path(".deps/MailCore2")
source = check_output(["git","show","HEAD:Package.swift"], cwd=folder, text=True)
source = source.replace('name: "MailCore2",', 'name: "MailCore2", defaultLocalization: "en",', 1)
source = source.replace('exclude: [', 'exclude: ["example",')
source = source.replace('path: ".",\n            sources:', 'path: ".", exclude: ["example"],\n            sources:')
(folder / "Package.swift").write_text(source)
FIX
if [[ ! -x .deps/xcodegen/bin/xcodegen ]]; then
    curl -fsSL --retry 3 https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip -o .deps/xcodegen.zip
    echo "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  .deps/xcodegen.zip" | shasum -a 256 -c -
    unzip -qo .deps/xcodegen.zip -d .deps
fi
.deps/xcodegen/bin/xcodegen generate
