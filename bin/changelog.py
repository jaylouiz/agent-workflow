#!/usr/bin/env python3
"""CHANGELOG.md (Keep a Changelog) helper for release.sh (#119). Python 3 standard library only.

  changelog.py bump <file>                 "<major|minor|patch> <reason>" from `## [Unreleased]`; exit 3: no entries
  changelog.py latest <file>               the newest released version (`## [X.Y.Z]`), nothing when there is none
  changelog.py notes <file> [<version>]    the cleaned Unreleased body, or the body of `## [<version>]`
  changelog.py cut <file> <version> <date> rewrite: an empty `## [Unreleased]`, then `## [<version>] - <date>` with the
                                           cleaned body (Breaking first, the rest in their order, a subsection that appears twice merged, an
                                           entry that appears twice and empty subsections dropped)
"""
import re
import sys

HEAD = re.compile(r"^## \[([^\]]+)\]")
OPEN_FENCE = re.compile(r"^ *(`{3,}|~{3,})(.*)$")  # a backtick fence's info string has no backtick
MINOR = {"Added", "Changed", "Deprecated", "Removed"}
PATCH = {"Fixed", "Security"}


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read().split("\n")


def section(lines, name):
    """(start, end) of the lines below the `## [name]` heading up to the next `## ` heading; None if absent."""
    for i, line in enumerate(lines):
        m = HEAD.match(line)
        if m and m.group(1) == name:
            j = i + 1
            while j < len(lines) and not lines[j].startswith("## "):
                j += 1
            return i, j
    return None


def parse(body):
    """[(subsection or None, [item, ...])] in first-seen order, subsections merged, items deduplicated.
    An item is a `- `/`* ` line with the lines below it up to the next such line, heading or unindented paragraph (blank
    lines and indented paragraphs inside it kept), or a paragraph of other lines. A code fence (``` or ~~~, CommonMark) belongs to its item whole."""
    groups, cur, item = {}, None, None
    order = []
    fence, blank = None, False

    def flush():
        nonlocal item
        if item is not None:
            while item and not item[-1].strip():
                item.pop()
            text = "\n".join(item)
            if text not in groups[cur]:
                groups[cur].append(text)
            item = None

    def enter(name):
        if name not in groups:
            groups[name] = []
            order.append(name)

    enter(None)
    for line in body:
        line = line.rstrip()
        if fence:
            wide = line.expandtabs(4)  # measured only: the line is kept as written
            ind = len(wide) - len(wide.lstrip(" "))
            # lenient: a closer at any indent closes (CommonMark would end the list item and open a new fence)
            closer = re.match(r"^ *" + re.escape(fence[0][0]) + "{%d,} *$" % len(fence[0]), wide)
            if closer or not line or ind >= fence[1] or not fence[1]:
                item.append(line)
                if closer:
                    fence = None
                continue
            fence = None  # a line indented less than an indented fence ends its list item, and the fence with it
        if line.startswith("### "):
            flush()
            cur = line[4:].strip()
            enter(cur)
        elif not line:
            if item is not None:
                item.append(line)
            blank = True
            continue
        elif re.match(r"^[-*] ", line) or item is None or (blank and not line[0].isspace()):
            flush()
            item = [line]
        else:
            item.append(line)
        m = OPEN_FENCE.match(line)
        if item is not None and m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
            fence = (m.group(1), len(line.expandtabs(4)) - len(line.expandtabs(4).lstrip(" ")))
        blank = False
    flush()
    first = ["Breaking"] if "Breaking" in groups else []
    rest = [n for n in order if n is not None and n != "Breaking"]
    return [(n, groups[n]) for n in [None] + first + rest if groups[n]]


def bullet(item):
    return re.match(r"^[-*] ", item) is not None and "\n\n" not in item


def render(groups):
    """Tight bullets one per line; a blank line around a paragraph or an item with blank lines inside."""
    out = []
    for name, items in groups:
        if out:
            out.append("")
        if name is not None:
            out += ["### " + name, ""]
        for i, it in enumerate(items):
            if i and not (bullet(items[i - 1]) and bullet(it)):
                out.append("")
            out += it.split("\n")
    return out


def unreleased(lines):
    s = section(lines, "Unreleased")
    if s is None:
        sys.exit("changelog.py: no '## [Unreleased]' heading")
    return s, parse(lines[s[0] + 1:s[1]])


def main(argv):
    if len(argv) < 3:
        sys.exit(__doc__)
    cmd, path = argv[1], argv[2]
    lines = read(path)
    if cmd == "latest":
        for line in lines:
            m = HEAD.match(line)
            if m and re.match(r"^\d+\.\d+\.\d+$", m.group(1)):
                print(m.group(1))
                break
        return 0
    if cmd == "notes" and len(argv) > 3:
        s = section(lines, argv[3])
        if s is None:
            sys.exit("changelog.py: no '## [%s]' heading" % argv[3])
        print("\n".join(render(parse(lines[s[0] + 1:s[1]]))))
        return 0
    (start, end), groups = unreleased(lines)
    if cmd == "notes":
        print("\n".join(render(groups)))
        return 0
    if cmd == "bump":
        names = [n for n, _ in groups]
        if not groups:
            return 3
        if "Breaking" in names:
            print("major a Breaking entry")
        elif any(n in MINOR for n in names):
            print("minor " + ", ".join(n for n in names if n in MINOR) + " entries, no Breaking")
        elif all(n in PATCH for n in names):
            print("patch " + ", ".join(names) + " entries only")
        else:
            other = [n or "(no subsection)" for n in names if n not in PATCH]
            print("minor unknown subsection " + ", ".join(other) + " counted as minor")
        return 0
    if cmd == "cut" and len(argv) == 5:
        if not groups:
            sys.exit("changelog.py: '## [Unreleased]' has no entries")
        new = lines[:start] + ["## [Unreleased]", "", "## [%s] - %s" % (argv[3], argv[4]), ""] + render(groups) + [""]
        new += lines[end:]
        with open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(new))
        return 0
    sys.exit(__doc__)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
