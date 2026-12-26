#!/usr/bin/env python3
"""Summarize native canvas replay reports (plain JSON or gzip). Times are milliseconds."""
import argparse
import gzip
import json
import math
from pathlib import Path


def percentiles(values):
    ordered = sorted(values)
    return [ordered[math.ceil(len(ordered) * p) - 1] for p in (0.5, 0.95, 1)]


def occupied_ms(calls, start, end):
    """Union of synchronous method intervals, clipped to a single observation window."""
    total = 0.0
    cursor = start
    for call in calls:
        left = max(start, call["start_ms"])
        if left >= end:
            break
        right = min(end, call["start_ms"] + call["duration_ms"])
        total += max(0, right - max(cursor, left))
        cursor = max(cursor, right)
    return total


def reader_metrics(rows):
    metrics = {}
    for row in rows:
        by_kind = {}
        for reader in row["native_readers"]:
            kind = reader["kind"]
            by_kind.setdefault(kind, []).extend(reader["calls"])
            for call in reader["calls"]:
                metrics.setdefault(f'{kind} {call["method"]}', []).append(call["duration_ms"])
        for kind, calls in by_kind.items():
            calls.sort(key=lambda c: c["start_ms"])
            metrics.setdefault(f"{kind} 每次手势占用", []).append(occupied_ms(calls, 0, math.inf))
        calls = sorted((c for group in by_kind.values() for c in group), key=lambda c: c["start_ms"])
        start = 0.0
        for gap in row["frame_gaps_ms"]:
            end = start + gap
            label = "超 33 ms 间隔" if gap > 33 else "其余间隔"
            metrics.setdefault(f"{label}内控件同步占用", []).append(occupied_ms(calls, start, end))
            start = end
    return metrics


def summarize(path):
    opener = gzip.open if path.suffix == ".gz" else open
    with opener(path, "rt", encoding="utf-8") as stream:
        report = json.load(stream)
        runs = report["runs"]
    print(f"\n{path.name}")
    if "pdf_scale_mode" in report:
        print("PDF 页缩放模式", report["pdf_scale_mode"])
    if report.get("input_clock") == "window_display_link":
        print("输入由窗口刷新回调驱动")
    if report.get("motion_path") == "stationary_canvas_moving_marker":
        print("采集对照 · 画布静止，仅移动原生色标")
    for gesture, title in (("pan", "平移"), ("zoom", "缩放")):
        rows = [row for row in runs if row["gesture"] == gesture]
        if not rows:
            print(f"{title} 无测量")
            continue
        print(f"{title} {len(rows)} 次，失败 {sum(not row['correct'] for row in rows)} 次")
        metrics = {"可见位移帧间隔": [v for row in rows for v in row["frame_gaps_ms"]]}
        gaps = metrics["可见位移帧间隔"]
        print(f"超过 33 ms 的可见间隔 {sum(gap > 33 for gap in gaps)}/{len(gaps)}")
        if report.get("pdf_scale_mode") == "fitWidth":
            error = max(abs(row["pdf_fit_width_error_pt"]) for row in rows)
            print(f"PDF 页宽与可用宽度最大偏差 {error:.2f} pt")
        if all("complete_capture_ms" in row for row in rows):
            full = [b - a for row in rows for a, b in zip(row["complete_capture_ms"], row["complete_capture_ms"][1:])]
            metrics["完整窗口采集帧间隔"] = full
            print(f"超过 33 ms 的完整窗口采集间隔 {sum(gap > 33 for gap in full)}/{len(full)}")
        if all("refresh_target_ms" in row for row in rows):
            for field, title in (("callback_ms", "输入回调间隔"), ("refresh_target_ms", "目标刷新间隔")):
                metrics[title] = [b - a for row in rows for a, b in zip(row[field], row[field][1:])]
        if all("input_start_ms" in row for row in rows):
            handlers, consecutive = [], []
            for row in rows:
                starts, ends = row["input_start_ms"], row["input_end_ms"]
                if not starts or len(starts) != len(ends):
                    raise ValueError("输入时间戳缺失")
                handlers.extend(end - start for start, end in zip(starts, ends))
                pixels = row["pixel_moved_ms"]
                consecutive.extend(b - a for a, b in zip(pixels, pixels[1:]))
                if not pixels:
                    continue
                stages = {"等待首笔输入": starts[0], "首笔输入到首个可见位移": pixels[0] - starts[0]}
                if row["layout_observed_ms"]:
                    layout = row["layout_observed_ms"][0]
                    stages.update({"首笔输入到首次观察到布局": layout - starts[0],
                                   "首次观察到布局到首个可见位移": pixels[0] - layout})
                for label, value in stages.items():
                    metrics.setdefault(label, []).append(value)
            metrics.update({"输入处理": handlers, "相邻可见位移": consecutive})
        if all("host_layout_durations_ms" in row for row in rows):
            durations = [row["host_layout_durations_ms"] for row in rows]
            metrics["单次宿主布局"] = [t for group in durations for t in group]
            metrics["每次手势的宿主布局总耗时"] = [sum(group) for group in durations]
            print(f"宿主布局共 {sum(map(len, durations))} 次")
        if all("reader_geometry" in row for row in rows):
            for kind in sorted({item["kind"] for row in rows for item in row["reader_geometry"]}):
                geometry = [item for row in rows for item in row["reader_geometry"] if item["kind"] == kind]
                origins = sum(item["origin_changes"] for item in geometry)
                sizes = sum(item["size_changes"] for item in geometry)
                print(f"{kind} · {len(geometry)} 份逐手势记录，位置变化 {origins} 次，尺寸变化 {sizes} 次")
        if all("native_readers" in row for row in rows):
            metrics.update(reader_metrics(rows))
        print("项目\t样本数\tp50\tp95\t最大值 (ms)")
        for label, values in metrics.items():
            if values:
                fields = "\t".join(f"{v:.2f}" for v in percentiles(values))
                print(f"{label}\t{len(values)}\t{fields}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports", type=Path, nargs="+")
    for report in parser.parse_args().reports:
        summarize(report)
