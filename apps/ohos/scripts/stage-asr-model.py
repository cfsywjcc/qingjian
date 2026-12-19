#!/usr/bin/env python3
"""把随包自带的本地语音模型拷进 rawfile（测试期用，确认流程后再改回按需下载）。

    python apps/ohos/scripts/stage-asr-model.py

默认只随包带 160ms 档（低延迟，缺省档）的五个运行文件到
apps/ohos/entry/src/main/resources/rawfile/models/asr/160ms/；
这些文件不入库（见 apps/ohos/.gitignore），删掉 rawfile/models/ 即可回到纯在线下载。
"""

from __future__ import annotations

import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent.parent
RAWFILE = ROOT / "apps/ohos/entry/src/main/resources/rawfile"
TIER = "160ms"
SRC_DIR = ROOT / "model/downloads" / TIER / (
    "sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05"
)
FILES = ["encoder.int8.onnx", "decoder.onnx", "joiner.int8.onnx", "tokens.txt", "bpe.model"]


def main() -> int:
    out = RAWFILE / "models/asr" / TIER
    out.mkdir(parents=True, exist_ok=True)
    for name in FILES:
        origin = SRC_DIR / name
        if not origin.is_file():
            sys.exit(f"缺少模型文件 {origin}；先准备 model/downloads/{TIER}/ 下的模型")
        target = out / name
        if target.is_file() and target.stat().st_size == origin.stat().st_size:
            continue
        shutil.copy2(origin, target)
    total = sum((out / n).stat().st_size for n in FILES)
    print(f"asr model: bundled {TIER} into {out} ({total / 1048576:.1f} MB, {len(FILES)} files)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
