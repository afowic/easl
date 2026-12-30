#!/usr/bin/env python3
"""Every toolchain version is pinned, and each place that repeats one agrees. Usage: check-toolchain-pins.py [ROOT]"""

import re
import sys
from pathlib import Path

SELECTOR = "scripts/select-ci-swift.sh"
BUILDS_SWIFT = re.compile(r"\bswift (build|run|test|package)\b|\bswiftc\b|scripts/(bundle|notarize)\.sh|release-compatibility\.py")
OWN_TOOLCHAIN = re.compile(r"xcode-select\s+(-s|--switch)|\bDEVELOPER_DIR\b|\bSDKROOT\b|setup-xcode|setup-swift")
# Unpinned before this check existed. Pin it, then delete its entry.
UNPINNED_BUN = {".github/workflows/desktop-proofs.yml"}

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
errors = []


def read(path):
    try:
        return (root / path).read_text()
    except FileNotFoundError:
        errors.append(f"{path}: not found. If it moved, update scripts/check-toolchain-pins.py.")
        return ""


def find(path, pattern, text):
    found = re.findall(pattern, text, re.M)
    if not found:
        errors.append(f"{path}: no match for '{pattern}'. If the pin moved, update scripts/check-toolchain-pins.py.")
    return found


def agree(what, pins):
    """pins: (place, value) pairs that must all have one value."""
    if len({value for _, value in pins}) > 1:
        errors.append(f"{what} differs: " + ", ".join(f"{place} has {value}" for place, value in pins) + ". Use one.")


def block(lines, start):
    """The YAML list item or key at lines[start], with everything indented below it."""
    indent = len(lines[start][1]) - len(lines[start][1].lstrip())
    end = start + 1
    while end < len(lines) and (not lines[end][1].strip() or len(lines[end][1]) - len(lines[end][1].lstrip()) > indent):
        end += 1
    return lines[start:end]


bun, setups_of_go = [], 0
workflows = sorted(root.glob(".github/workflows/*.yml"))
if not workflows:
    errors.append(".github/workflows: no workflows found, so nothing was checked.")
for workflow in workflows:
    path = workflow.relative_to(root).as_posix()
    lines = [(n, "" if line.lstrip().startswith("#") else line) for n, line in enumerate(workflow.read_text().splitlines(), 1)]
    anchors = {}
    for i, (n, line) in enumerate(lines):
        if match := re.match(r"\s*- &([\w-]+)", line):
            anchors[match[1]] = block(lines, i)
        if match := OWN_TOOLCHAIN.search(line):
            errors.append(f"{path}:{n}: '{match[0]}' picks a toolchain here. Use the step `run: {SELECTOR}`.")
        if re.search(r"\bmacos-latest\b", line):
            errors.append(f"{path}:{n}: macos-latest moves by itself. Use xcode-27, or a numbered image for a job without Swift.")
        if re.match(r"\s*go-version:", line):
            errors.append(f"{path}:{n}: use `go-version-file: easld/go.mod` (or conformance/go.mod), not go-version.")
        if "actions/setup-go@" in line:
            setups_of_go += 1
        if "oven-sh/setup-bun@" in line:
            start = next(j for j in range(i, -1, -1) if lines[j][1].lstrip().startswith("- "))
            step = "\n".join(text for _, text in block(lines, start))
            if match := re.search(r"bun-version:\s*['\"]?([\d.]+)['\"]?\s*$", step, re.M):
                bun.append((f"{path}:{n}", match[1]))
                if path in UNPINNED_BUN:
                    errors.append(f"{path}:{n}: Bun is pinned now. Delete the file from UNPINNED_BUN in scripts/check-toolchain-pins.py.")
            elif path not in UNPINNED_BUN:
                errors.append(f"{path}:{n}: setup-bun takes whatever is newest. Add `with: bun-version:`, as portable.yml has.")

    jobs = next((i for i, (_, line) in enumerate(lines) if line == "jobs:"), len(lines))
    for i in range(jobs, len(lines)):
        if not re.match(r"  [\w-]+:\s*$", lines[i][1]):
            continue
        job = []
        for n, line in block(lines, i):
            alias = re.match(r"\s*- \*([\w-]+)\s*$", line)
            job += [(n, text) for _, text in anchors.get(alias[1], [])] if alias else [(n, line)]
        selected = next((k for k, (_, line) in enumerate(job) if SELECTOR in line), None)
        builds = next((k for k, (_, line) in enumerate(job) if BUILDS_SWIFT.search(line)), None)
        xcode = any(re.match(r"    runs-on:\s*xcode-", line) for _, line in job)
        if (builds is not None and (selected is None or selected > builds)) or (xcode and selected is None):
            n = job[builds if builds is not None else 0][0]
            errors.append(f"{path}:{n}: job {lines[i][1].strip(' :')} uses the runner's own Swift. Add `run: {SELECTOR}` before it.")

selector = read(SELECTOR)
for pattern in (r"xcrun --sdk macosx --show-sdk-path", r"SDKROOT=.*>> \"\$GITHUB_ENV\"", r"Build version \w+", r"Swift version \d"):
    find(SELECTOR, pattern, selector)

go = []
for path in ["go.work", *sorted(p.relative_to(root).as_posix() for p in root.glob("*/go.mod"))]:
    for name, version in find(path, r"^(go|toolchain) (?:go)?([\d.]+)", read(path)):
        go.append((f"{path} ({name})", version + ".0" if version.count(".") == 1 else version))
agree("The Go version", go)
if not setups_of_go:
    errors.append(".github/workflows: no setup-go step found, so go-version-file was not checked.")

channel = find("clients/desktop/rust-toolchain.toml", r'^channel = "([^"]+)"', read("clients/desktop/rust-toolchain.toml"))
minimum = find("clients/desktop/Cargo.toml", r'^rust-version = "([^"]+)"', read("clients/desktop/Cargo.toml"))
agree("The Rust version", [("rust-toolchain.toml", v) for v in channel] + [("Cargo.toml", v) for v in minimum])

agree("The Bun version", bun)

# zmx: offload-setup.sh lists every platform's checksum, so the others' must be among them.
offload = read("scripts/offload-setup.sh")
fetch = read("scripts/fetch-zmx.sh")
zmx = [("scripts/offload-setup.sh", v) for v in find("scripts/offload-setup.sh", r"^zmx_version=([\d.]+)", offload)]
zmx += [("scripts/fetch-zmx.sh", v) for v in find("scripts/fetch-zmx.sh", r"^version=([\d.]+)", fetch)]
known = set(re.findall(r"\b[0-9a-f]{64}\b", offload))
for path, text in [("scripts/fetch-zmx.sh", fetch), *((w.relative_to(root).as_posix(), w.read_text()) for w in workflows)]:
    zmx += [(path, v) for v in re.findall(r"ZMX_VERSION:\s*['\"]?([\d.]+)", text)]
    for line in text.splitlines():
        if re.search(r"(?i)zmx_sha256|platform=", line):
            for digest in set(re.findall(r"\b[0-9a-f]{64}\b", line)) - known:
                errors.append(f"{path}: zmx checksum {digest[:12]}… is not in scripts/offload-setup.sh. Update both, or use scripts/fetch-zmx.sh.")
agree("The zmx version", zmx)

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print(f"Toolchain pins agree in {len(workflows)} workflows.")
