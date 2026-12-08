"""Write the changelog a release shows.

Two forms, both made from the repo at build time; neither ships in the zip
(see .pkgmeta), which carries the full CHANGELOG.md.

The short form is what CurseForge and Wago show a player deciding whether to
update:

    python3 .github/release-changelog.py --short v2.1.0 > .github/release-changelog.md

It is the version's opening lines from CHANGELOG.md, then the in-game What's
new for that version (Core/WhatsNew.lua's groups, in English from
Core/Locales.lua): the same release, condensed, so nobody writes a third text.
The version before it always follows in the same short form (its headline
kept, a note such as "restart the game" left out: it was that update's), then
a line saying how many changes the full list has and a link to it. A version
What's new does not hold (a patch release, or one whose news is not written
yet) is given by its own CHANGELOG section instead: whole when it is the
version being tagged, and only if it is short when it is the one before. A
section of the tagged version named in CARRY (License) is carried whole: a
player should read it once, and What's new has no line for it.

The full form is what the GitHub release shows, and what this prints without
--short: the newest five versions in CHANGELOG.md, then the link.

    python3 .github/release-changelog.py v2.1.0 > notes.md

The newest heading must be the version being tagged: v1.40.2 needs
"## 1.40.2" on top, and a beta (v1.50.0-beta.1) needs the version it will ship
as, "## 1.50.0". A tag with no section of its own stops the release here,
before anything is built or uploaded.
"""

import re
import sys

KEEP = 5            # versions in the full form
SHORT_KEEP = 2      # the short form: the version tagged and the one before it
SHORT_SECTION = 30  # the one before, without What's new: shown if this short
CARRY = ("License",)  # the tagged version's sections the short form keeps whole
FULL_CHANGELOG = "https://github.com/egsherlock/Postbox/blob/main/CHANGELOG.md"
WHATSNEW = "Core/WhatsNew.lua"
LOCALES = "Core/Locales.lua"
GAMES = {"forever": "WoW Forever", "retail": "Retail"}


def fail(message):
    # "::error::" is how a GitHub Actions log marks the line that failed the run.
    sys.stderr.write("::error::" + message + "\n")
    sys.exit(1)


def warn(message):
    sys.stderr.write("::warning::" + message + "\n")


def lua_string(text, at):
    """The Lua string literal opening at text[at] ('"'), decoded."""
    out = bytearray()
    i = at + 1
    simple = {"n": b"\n", "t": b"\t", "\\": b"\\", '"': b'"', "'": b"'"}
    while text[i] != '"':
        c = text[i]
        if c == "\\":
            n = text[i + 1]
            if n.isdigit():
                m = re.match(r"\d{1,3}", text[i + 1:])
                out.append(int(m.group(0)))
                i += 1 + len(m.group(0))
                continue
            out += simple.get(n, n.encode("utf-8"))
            i += 2
            continue
        out += c.encode("utf-8")
        i += 1
    return out.decode("utf-8")


def english(locales, key):
    """L[key] as the file first sets it: the English block comes first."""
    m = re.search(r'L\["' + re.escape(key) + r'"\]\s*=\s*"', locales)
    if not m:
        return None
    return lua_string(locales, m.end() - 1)


def whats_new(version):
    """What's new's groups for `version`: [(heading, [lines])], or None."""
    try:
        with open(WHATSNEW, encoding="utf-8") as f:
            source = f.read()
        with open(LOCALES, encoding="utf-8") as f:
            locales = f.read()
    except OSError:
        return None
    m = re.search(r'\{\s*version\s*=\s*"' + re.escape(version) + r'"\s*,\s*groups\s*=\s*\{', source)
    if not m:
        return None
    # The release's groups run to the brace that closes them.
    depth, i = 1, m.end()
    while depth and i < len(source):
        depth += {"{": 1, "}": -1}.get(source[i], 0)
        i += 1
    groups = []
    for entry in re.findall(r"\{([^{}]*)\}", source[m.end():i - 1]):
        keys = re.findall(r'"([^"]+)"', entry)
        game = re.search(r'game\s*=\s*"([^"]+)"', entry)
        if game:
            heading, lines_key = GAMES.get(game.group(1), game.group(1)), keys[-1]
        elif len(keys) == 2:
            heading, lines_key = english(locales, keys[0]), keys[1]
        else:
            return None
        lines = english(locales, lines_key)
        if not heading or not lines:
            return None
        groups.append((heading, [line for line in lines.split("\n") if line.strip()]))
    return groups or None


def trim(lines):
    lines = list(lines)
    while lines and not lines[0].strip():
        lines.pop(0)
    while lines and not lines[-1].strip():
        lines.pop()
    return lines


def headline(opening):
    """The opening's bold paragraphs only: what the version is, not what to do."""
    kept, para = [], []
    for line in list(opening) + [""]:
        if line.strip():
            para.append(line)
            continue
        if para and para[0].startswith("**"):
            kept += ([""] if kept else []) + para
        para = []
    return kept


def carried(section, name):
    """The section's "### name" part, heading and all, or nothing."""
    for i, line in enumerate(section):
        if line.strip() == "### " + name:
            j = i + 1
            while j < len(section) and not section[j].startswith("### "):
                j += 1
            return [""] + trim(section[i:j])
    return []


def short_form(lines, starts, version):
    out, counted = [], 0
    for n in range(min(SHORT_KEEP, len(starts))):
        a = starts[n]
        b = starts[n + 1] if n + 1 < len(starts) else len(lines)
        section = trim(lines[a:b])
        name = section[0][3:].split()[0] if section[0][3:].split() else ""
        groups = whats_new(name)
        if groups:
            # The heading, the section's opening lines, then What's new's groups.
            opening = []
            for line in section[1:]:
                if line.startswith("### "):
                    break
                opening.append(line)
            if n > 0:
                opening = headline(opening)
            part = trim([section[0], ""] + trim(opening))
            for heading, entries in groups:
                part += ["", "### " + heading, ""] + ["- " + entry for entry in entries]
            if n == 0:
                for name_ in CARRY:
                    part += carried(section, name_)
        elif n == 0:
            warn("What's new has no release %s: the short changelog is its CHANGELOG.md section, whole." % name)
            part = section
        elif len(section) <= SHORT_SECTION:
            part = section
        else:
            break
        if n == 0:
            counted = sum(1 for line in section if line.startswith("- "))
        out += ([""] if out else []) + part
    out += [
        "",
        "---",
        "",
        "This is the short list. All %d changes in %s, and every earlier version, are in the "
        "[full changelog on GitHub](%s)." % (counted, version, FULL_CHANGELOG),
    ]
    return out


def full_form(lines, starts):
    end = starts[KEEP] if len(starts) > KEEP else len(lines)
    body = trim(lines[starts[0]:end])
    body += [
        "",
        "---",
        "",
        "Every earlier version is in the [full changelog on GitHub](%s)."
        % FULL_CHANGELOG,
    ]
    return body


def main(argv):
    args = argv[1:]
    short = "--short" in args
    args = [a for a in args if a != "--short"]
    if len(args) not in (1, 2):
        fail("usage: release-changelog.py [--short] TAG [CHANGELOG.md]")
    tag = args[0]
    path = args[1] if len(args) == 2 else "CHANGELOG.md"

    with open(path, encoding="utf-8") as f:
        lines = f.read().splitlines()

    starts = [i for i, line in enumerate(lines) if line.startswith("## ")]
    if not starts:
        fail(path + " has no version headings")

    version = tag[1:] if tag.startswith("v") else tag
    version = version.split("-")[0]  # 1.50.0-beta.1 ships as 1.50.0
    top = lines[starts[0]][3:].split()
    if not top or top[0] != version:
        fail("%s is tagged, but the newest section in %s is \"%s\". "
             "Write its changelog as \"## %s\" before tagging."
             % (tag, path, lines[starts[0]], version))

    body = short_form(lines, starts, version) if short else full_form(lines, starts)

    # Bytes, not text: the same UTF-8 and the same line endings on any machine.
    sys.stdout.buffer.write(("\n".join(body) + "\n").encode("utf-8"))


if __name__ == "__main__":
    main(sys.argv)
