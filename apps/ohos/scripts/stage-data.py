#!/usr/bin/env python3
"""鸿蒙随包数据：data/generated/ 的产品数据优先，没有就退回 assets/sample/ 样例（与安卓 stageData、mac bundle.sh 同一规矩）。

    python apps/ohos/scripts/stage-data.py   # 取好产品数据后（tools/release/data-fetch.sh）构建前跑一次

把文件拷进 entry/src/main/resources/rawfile/data/ 并写 manifest.json（文件名 → 字节数）；
DataBootstrap 启动时按 manifest 比对沙箱里已解的版本，变了才重解（产品数据上百 MB，不能每次启动都重写）。
"""

from __future__ import annotations

import gzip
import json
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent.parent
GENERATED = ROOT / "data/generated"
RAWFILE = ROOT / "apps/ohos/entry/src/main/resources/rawfile"
DATA = RAWFILE / "data"
# 随包词库按 tools/release/dicts.lock 从词库仓库取；鸿蒙没有越南语输入，不带越南语两本。
# wubi86 从 schemes/ 拿出来放数据目录顶层（壳找 data_dir/wubi86.qj）。
#
# 2026-12 安装包瘦身：开箱要能直接用的数据随包（基础词库 dict、英文词表 english、成语 idioms、手写模型）。
# 通用扩展词库 general、语言模型 lm、英文释义表 glossary-en、中文释义表 glossary-zh、语音模型都在
# 设置页「资源下载」按需下。改这里要同步 apps/ohos/entry/src/main/ets/settings/AssetSources.ets。
# 四张表在壳里都是可选的：general 少些词、lm 缺失降级词频整句、glossary-en 只服务青简翻译、
# glossary-zh 只影响「输入英文单词时显示中文释义」（assembly.rs 里各自 try，缺失只 warn，引擎照常装配）。
PRODUCT = ["dict.qj", "english.qj", "dicts/idioms.qj"]
# 暂无需要压缩的随包文件（dict.qj 是引擎装配的硬依赖，永远明文，不走解压）。
COMPRESS: list[str] = []
SAMPLE = ["dict.tsv", "glossary-en.tsv", "english.tsv"]
ALWAYS = ["emoji-zh.tsv", "emoji-en.tsv"]
# 手写识别模型（ochwpro，assets/handwriting，转换脚本 tools/ochw-convert）只 3.3 MB，随包开箱即用；
# 没转出来就跳过，手写面板提示「模型未就绪」，入口不灰（docs/design/harmony-handwriting.md）
HANDWRITING = ["handwriting/ochw_model_fp16.safetensors", "handwriting/char_index.json"]


def copy_into(source: Path, rel: str, target_rel: str | None = None) -> None:
    origin = source / rel
    if not origin.is_file():
        sys.exit(f"{origin} 缺失；先跑 tools/release/data-fetch.sh 或检查 assets/")
    target = DATA / (target_rel or rel)
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(origin, target)


def main() -> int:
    generated = (GENERATED / "dict.qj").is_file()
    DATA.mkdir(parents=True, exist_ok=True)
    # 清掉上次 stage 留下的、不再随包的文件（general/lm/handwriting 等改按需下载后，残留会继续占包体积、
    # manifest 也还列着它们）。入库的样例 dict.tsv / english.tsv 要留着（.gitignore 里 ! 保留）。
    keep = {"dict.tsv", "english.tsv", "manifest.json"}
    stuck: list[str] = []
    for stale in sorted(DATA.rglob("*"), reverse=True):
        if stale.is_file() and stale.name not in keep:
            try:
                stale.unlink()
            except OSError as e:
                # IDE（DevEco）开着工程时会锁住 rawfile 里的数据文件，删不掉。
                # 记下来最后提示：这些文件仍留在 rawfile 里，会被打进包，先关 IDE 再跑。
                stuck.append(f"{stale.relative_to(DATA)}（{e.strerror or e}）")
        elif stale.is_dir() and not any(stale.iterdir()):
            try:
                stale.rmdir()
            except OSError:
                pass
    if stuck:
        sys.exit("这些旧数据在 rawfile 里删不掉（多半是 DevEco 开着工程锁着文件），"
                 "它们还会被打进安装包。关掉 DevEco Studio 再跑一次：\n  " + "\n  ".join(stuck))
    if generated:
        for rel in PRODUCT:
            copy_into(GENERATED, rel)
        copy_into(GENERATED / "schemes", "wubi86.qj")
    else:
        for rel in SAMPLE:
            copy_into(ROOT / "assets/sample", rel)
    for rel in ALWAYS:
        copy_into(ROOT / "assets/emoji", rel)
    for rel in HANDWRITING:
        if (ROOT / "assets" / rel).is_file():
            copy_into(ROOT / "assets", rel)
    for rel in sorted((ROOT / "assets/levels").glob("levels-*.tsv")):
        copy_into(ROOT / "assets/levels", rel.name)
    # 大的随包数据压成 .qjz（gzip -9），首启由内核解回同名 .qj；原文件不进 rawfile
    for rel in COMPRESS:
        plain = DATA / rel
        if not plain.is_file():
            continue
        with plain.open("rb") as src, gzip.open(plain.with_name(plain.name + "z"), "wb", compresslevel=9) as dst:
            shutil.copyfileobj(src, dst, 1 << 20)
        try:
            plain.unlink()
        except OSError as e:
            sys.exit(f"{plain.relative_to(DATA)} 压好了但原文件删不掉（{e.strerror or e}），"
                     "多半是 DevEco Studio 开着工程锁着文件；关掉 IDE 再跑，否则安装包会同时带 .qj 和 .qjz。")
    # 键一律 / 分隔（鸿蒙 rawfile 路径不认 Windows 反斜杠）；manifest 不算自己
    manifest = {p.relative_to(DATA).as_posix(): p.stat().st_size
                for p in sorted(DATA.rglob("*")) if p.is_file() and p.name != "manifest.json"}
    (DATA / "manifest.json").write_text(json.dumps(manifest), "utf-8")
    total = sum(manifest.values())
    print(f"随包数据 {len(manifest)} 个文件，共 {total / 1048576:.1f} MB：\n  " + "\n  ".join(manifest))
    return 0


if __name__ == "__main__":
    sys.exit(main())
