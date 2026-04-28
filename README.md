# forum-backupper

A POSIX shell tool for incrementally backing up forum boards. It crawls a forum board-by-board and thread-by-thread, saving each page as raw HTML and downloading all attachments. Subsequent runs only fetch what has actually changed.

## How it works

### Structure

The tool is made up of three layers:

- **`run.sh`** — entry point; loads a config file and starts the backup
- **`core.sh`** — forum-agnostic engine; handles crawling, change detection, directory management and metadata bookkeeping
- **`adapters/<name>.sh`** — forum-specific HTML parsing and URL construction

This separation means the core logic never needs to change when adding support for a new forum software — only a new adapter is needed.

### Output layout

```
backup/
└── <forum>/
    └── <board_id> - <board_name>/
        ├── .metadata
        └── <thread_id> - <thread_title>/
            ├── .metadata
            └── <page>/
                ├── page.html
                └── <attachments...>
```

Board and thread directories are named by ID and title. If a title changes between runs the directory is automatically renamed. Filenames are sanitised (HTML entities decoded, reserved characters replaced).

### Incremental sync

Forum boards sort threads by last activity, with the most recently active threads on page 1. The tool exploits this to avoid re-fetching the entire board on every run.

Each board's `.metadata` file stores an **activity tag** per thread (the text shown next to the thread in the board listing, indicating when it last had activity). On each run, the tool compares the live activity tag against the stored one. If they match, the thread is skipped; if they differ, the thread is re-synced from its last known page onwards.

The board page loop stops as soon as it reaches a page where every thread is unchanged — because if nothing on page N changed, nothing on pages N+1, N+2, … can have changed either (the board is sorted by activity).

### Full vs. incremental runs

The board `.metadata` file also stores `max_page_seen`: the highest page number ever successfully fetched from the board across all runs. Its presence indicates that the board has previously been fully scanned.

| State of `.metadata`                            | Behaviour                                                           |
|-------------------------------------------------|---------------------------------------------------------------------|
| No `max_page_seen` (first run, or interrupted)  | Scans every page; stops only when the board returns no more threads |
| Has `max_page_seen` (previous run completed)    | Stops at the first page with no changed threads                     |

If a run is interrupted (crash, manual kill, etc.) `max_page_seen` is never written, so the next run will scan the board in full and fill in anything that was missed.

Note that `max_page_seen` is not necessarily the current live page count of the board — it is a high-water mark of how far the script has ever fetched. If a re-run stops early at page 3 because nothing changed, pages beyond page 3 are not visited. This is harmless: those pages contain only old threads that are already fully backed up and have had no new activity. If new threads are added and the board grows, those new threads appear on page 1 and are caught there; the old threads pushed to the new last pages do not need to be re-fetched.

## Usage

```sh
./run.sh [--verbose] <config-file>
```

Example:

```sh
./run.sh configs/staredit.conf
./run.sh --verbose configs/staredit.conf
```

`--verbose` additionally prints a line listing skipped (unchanged) threads on each board page.

## Configuration

A config file is a plain shell script that sets four variables:

| Variable     | Description                                  |
|--------------|----------------------------------------------|
| `BASE_URL`   | Root URL of the forum                        |
| `ADAPTER`    | Name of the adapter to load from `adapters/` |
| `BOARDS`     | Space-separated list of board IDs to back up |
| `OUTPUT_DIR` | Directory where the backup will be written   |

Example (`configs/staredit.conf`):

```sh
BASE_URL="https://staredit.net"
ADAPTER="staredit"
BOARDS="13 15 14 41 8 9 10 11"
OUTPUT_DIR="./backup/staredit"
```

## Writing an adapter

An adapter is a shell script placed in `adapters/<name>.sh`. It must implement the following functions:

| Function                   | Arguments           | Returns                                      |
|----------------------------|---------------------|----------------------------------------------|
| `get_board_name`           | `board_id`          | Board display name                           |
| `get_board_page_url`       | `board_id`, `page`  | URL of that board page                       |
| `parse_board_total_pages`  | *(stdin: HTML)*     | Total number of pages in the board           |
| `parse_threads`            | *(stdin: HTML)*     | Lines of `thread_id\|activity_tag`           |
| `get_thread_page_url`      | `thread_id`, `page` | URL of that thread page                      |
| `get_thread_title`         | `html`, `thread_id` | Thread title                                 |
| `parse_thread_total_pages` | *(stdin: HTML)*     | Total number of pages in the thread          |
| `parse_attachments`        | *(stdin: HTML)*     | Lines of `url\|filename`                     |

## Dependencies

- `curl` — for fetching pages and attachments
- Standard POSIX utilities: `sed`, `awk`, `grep`, `find`, `tr`
