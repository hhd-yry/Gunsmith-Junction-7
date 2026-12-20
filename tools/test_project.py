"""Run Godot checks in a clean clone or local checkout, failing on script diagnostics."""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
SUITES = [
    ("run_tests", r"全部通过（(\d+) 项）"),
    ("assembly_tests", r"装配与套件测试 (\d+) 项，失败 0 项"),
    ("order_tests", r"订单验收测试 (\d+) 项，失败 0 项"),
    ("bench_tests", r"汇总：(\d+) 项，\1 项通过，0 项未通过。.*未命中 0 次"),
    ("trade_tests", r"交易簿测试 (\d+) 项，失败 0 项"),
    ("save_tests", r"存档测试 (\d+) 项，失败 0 项"),
    ("market_tests", r"行情测试 (\d+) 项，失败 0 项"),
    ("campaign_tests", r"剧情与声望测试 (\d+) 项，失败 0 项"),
    ("deal_tests", r"议价规则测试 (\d+) 项，失败 0 项"),
    ("finish_tests", r"涂装预览测试 (\d+) 项，失败 0 项"),
    ("mod_tests", r"改装与兼容测试 (\d+) 项，失败 0 项"),
    ("variant_art_tests", r"枪型外观测试 (\d+) 项，失败 0 项"),
    ("proof_tests", r"试射与返修测试 (\d+) 项，失败 0 项"),
    ("studio_tests", r"定制与交易联调测试 (\d+) 项，失败 0 项"),
    ("workshop_tests", r"经营流程测试 (\d+) 项，失败 0 项"),
]


def checked(args: list[str]) -> str:
    proc = subprocess.run(args, cwd=ROOT, stderr=subprocess.STDOUT, stdout=subprocess.PIPE,
                          encoding="utf-8", errors="replace", timeout=100)
    log = proc.stdout
    if proc.returncode or re.search(r"(?m)^\s*(?:SCRIPT |SHADER |FATAL )?ERROR:", log):
        print(log)
        raise SystemExit(f"Failed: {args[-1]} (exit {proc.returncode})")
    return log


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", default=os.getenv("GODOT", "godot"),
                        help="Use the console executable on Windows")
    options = parser.parse_args()
    cmd = [options.godot, "--headless", "--path", "game"]
    checked(cmd + ["--import"])
    print("PASS  Godot import")
    checked(cmd + ["--quit-after", "10"])
    print("PASS  Main scene")
    total = 0
    for suite, summary in SUITES:
        log = checked(cmd + ["--fixed-fps", "60", "--script", f"res://tests/{suite}.gd"])
        found = re.search(summary, log)
        if not found or int(found[1]) == 0:
            print(log)
            raise SystemExit(f"Missing success summary: {suite}")
        print(f"PASS  {suite}: {found[1]}")
        total += int(found[1])
    print(f"PASS  Godot assertions: {total}")
    checked([sys.executable, "-X", "utf8", "tools/validate_delivery.py", "--strict"])
    print("PASS  Model manifest and runtime copies")


if __name__ == "__main__":
    main()
