#!/usr/bin/env python3
"""Incremental, low-memory scanner for agycli transcript.jsonl token usage."""

import argparse
from datetime import datetime, timezone
import json
import os
import sys
import tempfile


def parse_int(value):
    if isinstance(value, bool):
        return 0
    if isinstance(value, int):
        return value if value > 0 else 0
    if isinstance(value, float):
        iv = int(value)
        return iv if iv > 0 else 0
    if isinstance(value, str):
        try:
            iv = int(value)
            return iv if iv > 0 else 0
        except ValueError:
            return 0
    return 0


def parse_local_date(iso_str):
    if not isinstance(iso_str, str) or not iso_str:
        return None
    text = iso_str.strip()
    if text.endswith("Z") or text.endswith("z"):
        text = text[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(text)
    except ValueError:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone().strftime("%Y-%m-%d")


def start_date_cutoff_ns(start_date):
    if not start_date:
        return None
    try:
        dt = datetime.strptime(start_date, "%Y-%m-%d")
    except ValueError:
        return None
    return int(dt.timestamp() * 1_000_000_000)


def load_cache(cache_file):
    if not cache_file:
        return {}
    try:
        with open(cache_file, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        if isinstance(data, dict):
            return data
    except (OSError, ValueError, TypeError):
        pass
    return {}


def save_cache_atomic(cache_file, cache):
    if not cache_file:
        return
    cache_dir = os.path.dirname(os.path.abspath(cache_file))
    tmp_path = None
    try:
        os.makedirs(cache_dir, exist_ok=True)
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=cache_dir,
            prefix=".agycli_cache_",
            suffix=".tmp",
            delete=False,
        ) as fh:
            tmp_path = fh.name
            json.dump(cache, fh, separators=(",", ":"))
        os.replace(tmp_path, cache_file)
        tmp_path = None
    except OSError:
        if tmp_path:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass


def add_usage(days_map, day, model, inp, cache_read, out):
    entry = days_map.get(day)
    if entry is None:
        entry = {
            "input": 0,
            "cache_read": 0,
            "output": 0,
            "models": {},
        }
        days_map[day] = entry

    entry["input"] += inp
    entry["cache_read"] += cache_read
    entry["output"] += out

    models = entry["models"]
    m_entry = models.get(model)
    if m_entry is None:
        m_entry = {
            "input": 0,
            "cache_read": 0,
            "output": 0,
        }
        models[model] = m_entry

    m_entry["input"] += inp
    m_entry["cache_read"] += cache_read
    m_entry["output"] += out


def merge_days(target, source, start_date):
    if not isinstance(source, dict):
        return
    for day, entry in source.items():
        if not isinstance(day, str) or (start_date and day < start_date):
            continue
        if not isinstance(entry, dict):
            continue
        models = entry.get("models")
        if isinstance(models, dict) and models:
            for model, m_entry in models.items():
                if not isinstance(model, str) or not isinstance(m_entry, dict):
                    continue
                inp = parse_int(m_entry.get("input"))
                cache_read = parse_int(m_entry.get("cache_read"))
                out = parse_int(m_entry.get("output"))
                if inp == 0 and cache_read == 0 and out == 0:
                    continue
                add_usage(target, day, model, inp, cache_read, out)
        else:
            inp = parse_int(entry.get("input"))
            cache_read = parse_int(entry.get("cache_read"))
            out = parse_int(entry.get("output"))
            if inp == 0 and cache_read == 0 and out == 0:
                continue
            add_usage(target, day, "unknown", inp, cache_read, out)


def scan_transcript(log_path):
    file_days = {}
    with open(log_path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except (ValueError, TypeError):
                continue
            if not isinstance(obj, dict):
                continue

            if (
                obj.get("type") != "PLANNER_RESPONSE"
                and "input_tokens" not in obj
                and "output_tokens" not in obj
            ):
                continue

            inp = parse_int(obj.get("input_tokens"))
            cache_read = parse_int(obj.get("cache_read_tokens"))
            out = parse_int(obj.get("output_tokens"))
            if inp == 0 and cache_read == 0 and out == 0:
                continue

            day = parse_local_date(obj.get("created_at"))
            if day is None:
                continue

            raw_model = obj.get("model")
            model = raw_model if isinstance(raw_model, str) and raw_model else "unknown"
            add_usage(file_days, day, model, inp, cache_read, out)

    return file_days


def main():
    parser = argparse.ArgumentParser(
        description="Scan agycli transcript.jsonl files for daily token usage."
    )
    parser.add_argument("--start-date", default="", help="Inclusive YYYY-MM-DD start date")
    parser.add_argument("--cache-file", default="", help="Path to JSON incremental cache file")
    parser.add_argument(
        "--brain-dir",
        default=os.path.expanduser(
            os.environ.get("NOTEBOOK_AGYCLI_BRAIN_DIR")
            or "~/.gemini/antigravity-cli/brain"
        ),
        help="Path to agycli brain directory",
    )
    args = parser.parse_args()

    start_date = args.start_date.strip()
    cache_file = args.cache_file.strip()
    brain_dir = os.path.expanduser(args.brain_dir)

    if not os.path.isdir(brain_dir):
        sys.stdout.write('{"days":{}}\n')
        return 0

    cutoff_ns = start_date_cutoff_ns(start_date)
    old_cache = load_cache(cache_file) if cache_file else {}
    new_cache = {}
    cache_dirty = False
    aggregated = {}

    try:
        with os.scandir(brain_dir) as entries:
            for entry in entries:
                try:
                    if not entry.is_dir(follow_symlinks=False):
                        continue
                except OSError:
                    continue

                log_path = os.path.join(
                    entry.path, ".system_generated", "logs", "transcript.jsonl"
                )
                try:
                    st = os.stat(log_path)
                except OSError:
                    continue

                if cutoff_ns is not None and st.st_mtime_ns < cutoff_ns:
                    continue

                mtime_ns = st.st_mtime_ns
                size = st.st_size
                cached = old_cache.get(log_path)
                if (
                    isinstance(cached, dict)
                    and cached.get("mtime_ns") == mtime_ns
                    and cached.get("size") == size
                    and isinstance(cached.get("days"), dict)
                ):
                    file_days = cached["days"]
                    new_cache[log_path] = cached
                else:
                    try:
                        file_days = scan_transcript(log_path)
                    except OSError:
                        continue
                    new_cache[log_path] = {
                        "mtime_ns": mtime_ns,
                        "size": size,
                        "days": file_days,
                    }
                    cache_dirty = True

                merge_days(aggregated, file_days, start_date)
    except OSError:
        sys.stdout.write('{"days":{}}\n')
        return 0

    if cache_file:
        if not cache_dirty and len(new_cache) != len(old_cache):
            cache_dirty = True
        if cache_dirty:
            save_cache_atomic(cache_file, new_cache)

    json.dump({"days": aggregated}, sys.stdout, separators=(",", ":"))
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
