#!/usr/bin/env python3
"""Report unsatisfied Recommends of the packages installed in a rootfs.

Usage: recommends-report.py ROOTFS EXCLUDE_NAMES_FILE OUTPUT

Reads ROOTFS/var/lib/dpkg/status (a plain file read; no package manager is
run). Every Recommends group (a|b|c) of an installed package that no installed
package satisfies (by name or Provides) is written to OUTPUT as
  <recommending package>: <group>  -> excluded (<name>) | NOT EXCLUDED
A group counts as deliberately left out when at least one of its alternatives
is named in EXCLUDE_NAMES_FILE (one package name per line). Exit status 1 if
any group is not covered, so the build fails.
"""
import re
import sys


def parse_status(path):
    paragraphs, cur, last = [], {}, None
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line:
                if cur:
                    paragraphs.append(cur)
                cur, last = {}, None
            elif line[0] in " \t":
                if last:
                    cur[last] += "\n" + line
            else:
                key, _, val = line.partition(":")
                cur[key] = val.strip()
                last = key
    if cur:
        paragraphs.append(cur)
    return paragraphs


def names(field):
    """'a (>= 1) | b:any, c' -> [['a', 'b'], ['c']]"""
    groups = []
    for grp in field.split(","):
        alts = []
        for alt in grp.split("|"):
            alt = re.sub(r"\(.*?\)|\[.*?\]|<.*?>", "", alt).strip()
            if alt:
                alts.append(alt.split(":")[0])
        if alts:
            groups.append(alts)
    return groups


def main(argv):
    if len(argv) != 4:
        print(__doc__, file=sys.stderr)
        return 2
    rootfs, excl_file, out = argv[1:]
    with open(excl_file, encoding="utf-8") as f:
        excluded = {l.strip() for l in f if l.strip()}
    installed, provided, pkgs = set(), set(), []
    for p in parse_status(rootfs + "/var/lib/dpkg/status"):
        if p.get("Status", "").split()[-1:] != ["installed"]:
            continue
        installed.add(p["Package"])
        for grp in names(p.get("Provides", "")):
            provided.update(grp)
        pkgs.append(p)
    have = installed | provided
    lines, uncovered = [], 0
    for p in sorted(pkgs, key=lambda x: x["Package"]):
        for grp in names(p.get("Recommends", "")):
            if any(a in have for a in grp):
                continue
            hit = [a for a in grp if a in excluded]
            if hit:
                verdict = "excluded (" + ", ".join(hit) + ")"
            else:
                verdict = "NOT EXCLUDED"
                uncovered += 1
            lines.append(f"{p['Package']}: {' | '.join(grp)}  -> {verdict}")
    with open(out, "w", encoding="utf-8") as f:
        f.write(f"# unsatisfied Recommends: {len(lines)}, not covered by exclude.list: {uncovered}\n")
        f.writelines(l + "\n" for l in lines)
    return 1 if uncovered else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
