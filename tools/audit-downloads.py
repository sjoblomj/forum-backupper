#!/usr/bin/env python3
"""Report signs of failed downloads in the backup directory.

Usage: tools/audit-downloads.py [backup-dir] [--report <file.tsv>]

Only reads local files. Exits with status 1 if a problem needs action.

It cannot find threads that were never discovered, since nothing on disk
records them. Finding those takes comparing against the live forum.
"""
import argparse
import collections
import json
import os
import re
import sys

LIVE_FORUMS = ["campaigncreations", "staredit", "warcraft2-online"]
WAYBACK_FORUMS = ["broodwarai", "stals", "wardraft-forums"]

# (kind, what it means), in report order. These need action.
PROBLEMS = [
    ("empty_html", "page.html is empty"),
    ("error_page", "page.html is the forum's error page"),
    ("truncated_html", "page.html has no closing </html> tag"),
    ("no_page_html", "page directory has no page.html"),
    ("html_without_json", "page.html was never converted"),
    ("bad_json", "page.json is empty or invalid"),
    ("thread_no_pages", "thread directory has no pages"),
    ("page_gap", "a page directory is missing from a thread"),
    ("last_page_mismatch", "thread .metadata disagrees with the pages on disk"),
    ("known_thread_missing_dir", "board .metadata lists a thread with no directory"),
    ("wayback_not_final", "snapshot will be retried on the next sync"),
]
# These are worth a look, but are normal on some forums.
NOTES = [
    ("no_posts", "valid page without posts (staredit lists such empty pages)"),
    ("pages_beyond_disk", "a page links further than the stored pages"),
    ("placeholder_title", "thread is named Thread-<id>"),
]
ERROR_PAGE = re.compile(r"<h3>Connection Problems</h3>")


def advertised_pages(forum, tid, html):
    """Returns the highest page number the HTML links to in this thread."""
    if forum == "staredit":
        found = [int(n) + 1 for n in re.findall(r"/topic/%s/(\d+)/" % tid, html)]
    elif forum == "warcraft2-online":
        found = [int(n) for n in re.findall(
            r'class="navPages" href="[^"]*[?&;]topic=%s\.\d+"[^>]*>(\d+)</a>' % tid, html)]
    else:
        found = [int(n) for n in re.findall(
            r'<li><a class="button" href="[^"]*start=\d+[^"]*" role="button">(\d+)</a></li>', html)]
    return max(found, default=0)


def load_json(path):
    try:
        with open(path, errors="replace") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return None


class Audit:
    def __init__(self):
        self.rows = []
        self.counts = collections.defaultdict(collections.Counter)

    def flag(self, forum, kind, path, detail=""):
        self.counts[forum][kind] += 1
        self.rows.append((forum, kind, path, detail))

    def page(self, forum, tid, page_path):
        """Audits a page directory, returning how many pages it advertises."""
        self.counts[forum]["pages"] += 1
        html_path = os.path.join(page_path, "page.html")
        json_path = os.path.join(page_path, "page.json")
        if not os.path.exists(html_path):
            self.flag(forum, "no_page_html", page_path)
            return 0
        with open(html_path, errors="replace") as fh:
            html = fh.read()

        failed = True
        if not html:
            self.flag(forum, "empty_html", html_path)
        elif ERROR_PAGE.search(html):
            self.flag(forum, "error_page", html_path)
        elif "</html>" not in html.lower():
            self.flag(forum, "truncated_html", html_path)
        else:
            failed = False

        if not os.path.exists(json_path):
            self.flag(forum, "html_without_json", page_path)
            return advertised_pages(forum, tid, html)
        doc = load_json(json_path)
        if doc is None:
            self.flag(forum, "bad_json", json_path)
        elif not doc.get("posts") and not failed:
            self.flag(forum, "no_posts", html_path)
        return advertised_pages(forum, tid, html)

    def thread(self, forum, tid, thread):
        self.counts[forum]["threads"] += 1
        if re.search(r" - Thread-\d+$", thread.name):
            self.flag(forum, "placeholder_title", thread.path)

        numbers, advertised = [], 0
        for page in os.scandir(thread.path):
            if page.is_dir() and page.name.isdigit():
                numbers.append(int(page.name))
                advertised = max(advertised, self.page(forum, tid, page.path))
        if not numbers:
            self.flag(forum, "thread_no_pages", thread.path)
            return

        top = max(numbers)
        gaps = sorted(set(range(1, top + 1)) - set(numbers))
        if gaps:
            self.flag(forum, "page_gap", thread.path, ",".join(map(str, gaps[:20])))
        if advertised > top:
            self.flag(forum, "pages_beyond_disk", thread.path, f"disk={top} advertised={advertised}")
        last_page = (load_json(os.path.join(thread.path, ".metadata")) or {}).get("last_page")
        if isinstance(last_page, int) and last_page > top:
            self.flag(forum, "last_page_mismatch", thread.path, f"metadata={last_page} disk={top}")

    def live_forum(self, forum, base):
        for board in os.scandir(base):
            if not (board.is_dir() and re.match(r"\d+ - ", board.name)):
                continue
            self.counts[forum]["boards"] += 1
            on_disk = set()
            for thread in os.scandir(board.path):
                match = re.match(r"(\d+) - ", thread.name)
                if thread.is_dir() and match:
                    on_disk.add(match.group(1))
                    self.thread(forum, match.group(1), thread)
            meta = load_json(os.path.join(board.path, ".metadata")) or {}
            for tid in sorted(set(meta.get("threads") or {}) - on_disk, key=int):
                self.flag(forum, "known_thread_missing_dir", board.path, tid)

    def wayback_forum(self, forum, base):
        snapshots = (load_json(os.path.join(base, ".metadata")) or {}).get("snapshots") or []
        self.counts[forum]["snapshots"] = len(snapshots)
        for snapshot in snapshots:
            status = str(snapshot.get("status", ""))
            if status in ("", "err") or status[0] in "05":
                self.flag(forum, "wayback_not_final", snapshot.get("url", "?"), status)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("backup_dir", nargs="?", default="backup")
    parser.add_argument("--report", help="write every flagged path to this TSV file")
    args = parser.parse_args()

    audit = Audit()
    for forum in LIVE_FORUMS + WAYBACK_FORUMS:
        base = os.path.join(args.backup_dir, forum)
        if not os.path.isdir(base):
            continue
        if forum in LIVE_FORUMS:
            audit.live_forum(forum, base)
        else:
            audit.wayback_forum(forum, base)

    problem_total = 0
    for forum, counts in audit.counts.items():
        sizes = ", ".join(f"{counts[k]} {k}" for k in ("boards", "threads", "pages", "snapshots") if counts[k])
        print(f"{forum}: {sizes}")
        for kind, meaning in PROBLEMS:
            if counts[kind]:
                problem_total += counts[kind]
                print(f"  PROBLEM {counts[kind]:6}  {kind}: {meaning}")
        for kind, meaning in NOTES:
            if counts[kind]:
                print(f"  note    {counts[kind]:6}  {kind}: {meaning}")

    if args.report:
        with open(args.report, "w") as fh:
            fh.write("forum\tkind\tpath\tdetail\n")
            for row in sorted(audit.rows):
                fh.write("\t".join(row) + "\n")

    print(f"\n{problem_total} problem(s) found.")
    return 1 if problem_total else 0


if __name__ == "__main__":
    sys.exit(main())
