#!/usr/bin/env python3
"""Check that a DAT subset still covers Vellichor's model tables.

The subset is uploaded once from the workstation and then reused by every CI
build. It only goes stale when the tables start naming a file it does not
hold, and when that happens the renderer silently draws the naked body for
that slot. This turns the silent case into a failed build with the list of
files to add.

A handful of table entries name files no retail install has. Those are
recorded at upload time in ABSENT.txt inside the subset, so they are known and
do not fail the check.

    ./check_corpus.py --vellichor ~/Code/Godot/Vellichor --corpus ./corpus
    ./check_corpus.py --vellichor ... --corpus ... --record-absent
"""

import argparse
import os
import sys

from extract_corpus import ARCHIVE_INDEX, dest_name, load_tables, required_paths

ABSENT_FILE = "ABSENT.txt"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--vellichor", required=True, help="path to the Vellichor project")
    ap.add_argument("--corpus", required=True, help="the extracted DAT subset")
    ap.add_argument("--record-absent", action="store_true",
                    help="write the missing paths to ABSENT.txt instead of failing")
    args = ap.parse_args()

    models, faces = load_tables(os.path.join(args.vellichor, "data", "models"))
    needed = required_paths(models, faces, args.vellichor)
    needed.update(ARCHIVE_INDEX)

    missing = sorted(rel for rel in needed
                     if not os.path.isfile(os.path.join(args.corpus, dest_name(rel))))
    absent_path = os.path.join(args.corpus, ABSENT_FILE)

    if args.record_absent:
        with open(absent_path, "w", encoding="utf-8") as fh:
            fh.write("".join(rel + "\n" for rel in missing))
        print(f"recorded {len(missing)} paths absent from the install")
        return 0

    known = set()
    if os.path.exists(absent_path):
        with open(absent_path, encoding="utf-8") as fh:
            known = {line.strip() for line in fh if line.strip()}

    stale = [rel for rel in missing if rel not in known]
    print(f"{len(needed):,} table paths, {len(missing) - len(stale)} known absent, "
          f"{len(stale)} missing from the subset")
    if stale:
        for rel in stale:
            print(f"  missing {rel}", file=sys.stderr)
        print("The DAT subset is stale. Re-run tools/portraits/push_corpus.sh "
              "on the workstation.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
