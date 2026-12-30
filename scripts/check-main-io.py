#!/usr/bin/env python3
"""No new file reads, writes or directory walks on the Mac app's main actor.

Reads the Swift source, so it needs no Mac and no build. A call counts when the code around it is
main-actor isolated as far as one file's braces and the type declarations tell: a `@MainActor` or AppKit
type, and no `offPool`, `ClientFiles.read`, detached task, dispatch queue, `nonisolated` or `@concurrent`
in between. It does not follow calls, so a blocking helper called from the main actor passes.

The calls the tree already had are in main-io-baseline.txt; only one more than that fails.
`--write-baseline` rewrites that file: for a merge from upstream, whose lines stay as they are.

Usage: scripts/check-main-io.py [--write-baseline] [ROOT]
"""

import datetime
import re
import sys
from collections import Counter
from pathlib import Path

SOURCES = ("Sources/CanvasApp", "Sources/CanvasCore")
BASELINE = "scripts/main-io-baseline.txt"
BLOCKING = re.compile(
    r"\b(?:Data|String|NSData|NSString|NSImage)\(\s*contentsOf(?:File)?\s*:"
    r"|\.write\(\s*(?:to|toFile)\s*:(?!\s*&)"
    r"|\.(?:contentsOfDirectory|subpathsOfDirectory|copyItem|moveItem|removeItem|replaceItemAt)\("
    r"|\.enumerator\(\s*at"
)
# Comments and string literals, blanked so that their braces and words don't count.
NOT_CODE = re.compile(r'//[^\n]*|/\*.*?\*/|(#*)"""(?:\\.|.)*?"""\1|(#+)"[^\n]*?"\2|"(?:\\.|[^"\\\n])*"', re.S)
DECLARATION = re.compile(r"\b(class|struct|enum|actor|extension|protocol|func|var|let|init|deinit|subscript)\b")
TYPES = ("class", "struct", "enum", "actor", "extension", "protocol")
# AppKit and WebKit declare these `@MainActor`, so their subclasses and conformers are too.
MAIN_BASE = re.compile(
    r"(?:NS|WK)\w*(?:View|Controller|Window|Panel|Control|Field|Button|Responder|Application|Delegate|DataSource)"
)
# Closures that leave the caller's actor, by the call they are given to.
OFF_CALL = re.compile(
    r"^(?:offPool|ClientFiles\.(?:read|enqueue)|Task\.detached|Thread\.detachNewThread"
    r"|(?:DispatchQueue\.global|[\w.]*[qQ]ueue)\.async(?:After)?|[\w.]*\.addTask)$"
)
MAIN_CALL = re.compile(r"^(?:MainActor\.(?:run|assumeIsolated)|DispatchQueue\.main\.(?:async|asyncAfter|sync))$")
ALLOW = re.compile(r"//\s*main-io:\s*\S.*\(until (\d{4}-\d{2}-\d{2}), approved \S[^)]*\)")


def blank(source):
    return NOT_CODE.sub(lambda match: re.sub(r"[^\n]", " ", match[0]), source)


def header(code, brace):
    """What opens the block at `brace`: the text back to the previous brace or semicolon."""
    start = max(code.rfind(mark, 0, brace) for mark in "{};") + 1
    return code[start:brace]


def declaration(head):
    """The declaration `head` ends in as (keyword, its attributes and signature), or None."""
    depth, found = 0, None
    for match in re.finditer(r"[()\[\]]|" + DECLARATION.pattern, head):
        if match[0] in "([":
            depth += 1
        elif match[0] in ")]":
            depth -= 1
        elif depth == 0 and not re.match(r"\s*:", head[match.end() :]):
            if match[0] == "class" and re.match(r"\s+(?:func|var)\b", head[match.end() :]):
                continue
            found = match
    if not found:
        return None
    # An `if let` or a local above a call with a trailing closure is not what the brace opens.
    if found[1] in ("let", "var") and ("=" in head[found.end() :] or re.search(r"\b(?:if|guard|while)\b", head)):
        return None
    lines = head[: found.start()].split("\n")
    attributes = [lines.pop()]
    while lines and re.fullmatch(r"(?:\s*(?:@\w+(?:\([^)]*\))?|public|private|internal|fileprivate|final|open))*\s*", lines[-1]):
        attributes.append(lines.pop())
    return found[1], " ".join(attributes), head[found.end() :]


def called(code, brace):
    """The call the closure at `brace` is given to, without its arguments: `DispatchQueue.global.async`."""
    index, chain = brace - 1, []
    while index >= 0:
        character = code[index]
        if character in " \t\n":
            index -= 1
        elif character == "(" and not chain:
            index -= 1
        elif character == ")":
            depth = 0
            while index >= 0:
                depth += {")": 1, "(": -1}.get(code[index], 0)
                index -= 1
                if depth == 0:
                    break
        else:
            word = re.search(r"[\w.?!]+$", code[max(0, index - 80) : index + 1])
            if not word:
                break
            chain.append(word[0])
            index -= len(word[0])
            # A chain goes on only across a dot.
            if not word[0].startswith(".") and not code[: index + 1].rstrip().endswith("."):
                break
    return "".join(reversed(chain)).replace("?", "").replace("!", "")


def type_names(signature):
    """(name, inherited names) of a type declaration's signature."""
    head = signature.split(" where ")[0]
    name, _, bases = head.partition(":")
    name = re.match(r"\s*([\w.]*)", name)[1]
    return name, re.findall(r"[A-Za-z_][\w.]*", re.sub(r"<[^>]*>", "", bases))


def main_types(codes):
    """The names of the types that are main-actor isolated, across all files."""
    declared = []
    for code in codes:
        for brace in re.finditer(r"\{", code):
            found = declaration(header(code, brace.start()))
            if found and found[0] in TYPES:
                declared.append((found[1], *type_names(found[2])))
    main, grew = set(), True
    while grew:
        before = len(main)
        for attributes, name, bases in declared:
            if "@MainActor" in attributes or any(base in main or MAIN_BASE.fullmatch(base) for base in bases):
                main.add(name)
        grew = len(main) != before
    return main


def calls_on_main(code, main):
    """The line numbers of the blocking calls in `code` that run on the main actor."""
    events = sorted(
        [(match.start(), match[0]) for match in re.finditer(r"[{}]", code)]
        + [(match.start(), "call") for match in BLOCKING.finditer(code)]
    )
    stack, lines = [False], []
    for position, event in events:
        if event == "call":
            if stack[-1]:
                lines.append(code.count("\n", 0, position) + 1)
        elif event == "}":
            if len(stack) > 1:
                stack.pop()
        else:
            found = declaration(header(code, position))
            isolated = stack[-1]
            if found:
                keyword, attributes, signature = found
                if keyword in TYPES:
                    name, _ = type_names(signature)
                    isolated = "nonisolated" not in attributes and ("@MainActor" in attributes or name in main)
                elif "@MainActor" in attributes:
                    isolated = True
                elif "nonisolated" in attributes or "@concurrent" in attributes:
                    isolated = False
            else:
                call = called(code, position)
                opening = code[position + 1 : position + 160].split("\n")[0]
                if MAIN_CALL.match(call) or re.match(r"[^{}]*@MainActor\b[^{}]*\bin\b", opening):
                    isolated = True
                elif OFF_CALL.match(call):
                    isolated = False
            stack.append(isolated)
    return sorted(set(lines))


def scan(root):
    """(path, line number, line) of every blocking call on the main actor, and how many files were read."""
    paths = sorted(path for folder in SOURCES for path in (root / folder).rglob("*.swift"))
    sources = {path: path.read_text(encoding="utf-8") for path in paths}
    codes = {path: blank(source) for path, source in sources.items()}
    main = main_types(codes.values())
    found = []
    for path, code in codes.items():
        lines = sources[path].split("\n")
        for number in calls_on_main(code, main):
            found.append((path.relative_to(root).as_posix(), number, lines[number - 1].strip()))
    return found, len(paths)


def allowed(line, today):
    match = ALLOW.search(line)
    return bool(match) and datetime.date.fromisoformat(match[1]) >= today


def main(arguments):
    write = "--write-baseline" in arguments
    rest = [argument for argument in arguments if argument != "--write-baseline"]
    root = Path(rest[0]) if rest else Path(__file__).resolve().parents[1]
    found, files = scan(root)
    if not files:
        print(f"Nothing checked: no Swift file in {' or '.join(SOURCES)} under {root}.", file=sys.stderr)
        return 75
    baseline = root / BASELINE
    if write:
        entries = "".join(sorted(f"{path}\t{line}\n" for path, _, line in found if not ALLOW.search(line)))
        baseline.write_text(entries, encoding="utf-8")
        return 0
    known = Counter(baseline.read_text(encoding="utf-8").splitlines() if baseline.exists() else [])
    today = datetime.date.today()
    status = 0
    for path, number, line in found:
        if allowed(line, today):
            continue
        entry = f"{path}\t{line}"
        if known[entry]:
            known[entry] -= 1
            continue
        status = 1
        print(f"{path}:{number}: file I/O on the main actor: {line}", file=sys.stderr)
    if status:
        print(
            "Move it off the main actor: `await offPool { … }`, or `ClientFiles.read`/`ClientFiles.enqueue` for the"
            " app's own client files (ordered writes). Board files go through `BoardStore`. If it has to block the"
            " main actor, end the line with `// main-io: <reason> (until YYYY-MM-DD, approved <person>)`.",
            file=sys.stderr,
        )
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
