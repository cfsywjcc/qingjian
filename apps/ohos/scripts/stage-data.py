#!/usr/bin/env python3
"""鸿蒙随包数据：全部放安装包 resfile 资源目录（安装时系统自动解出，运行时经 context.resourceDir 只读直用，
不需要 DataBootstrap 解包、不需要 qj_asset 解压安装）。data/generated/ 的产品数据优先，没有就退回 assets/sample/ 样例。

    python apps/ohos/scripts/stage-data.py   # 取好产品数据后（tools/release/data-fetch.sh）构建前跑一次

把文件拷进 entry/src/main/resources/resfile/data/。词库 .qj 与语音模型运行文件都是成品直放；
扩展词库 / 释义表 / 语言模型 / 语音模型的压缩包先在本机解开（来源与 SHA-256 见 BUNDLED 与 docs/notes/ohos-ondemand-downloads.md）。
"""

from __future__ import annotations

import gzip
import hashlib
import json
import shutil
import sys
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent.parent
GENERATED = ROOT / "data/generated"
RESFILE = ROOT / "apps/ohos/entry/src/main/resources/resfile"
DATA = RESFILE / "data"
# 随包词库按 tools/release/dicts.lock 从词库仓库取；鸿蒙没有越南语输入，不带越南语两本。
# wubi86 从 schemes/ 拿出来放数据目录顶层（壳找 data_dir/wubi86.qj）。
#
# 2026-12-26 起应用完全离线且改用 resfile 直读：通用扩展词库 general、语言模型 lm、英文释义表
# glossary-en、中文释义表 glossary-zh、语音模型（只用 480ms 档）全部解开成品随包，不再按需下载。
# 压缩包来源与 SHA-256 见下方 BUNDLED，与 docs/notes/ohos-ondemand-downloads.md 一致。
# 四张表在壳里都是可选的：general 少些词、lm 缺失降级词频整句、glossary-en 只服务青简翻译、
# glossary-zh 只影响「输入英文单词时显示中文释义」（assembly.rs 里各自 try，缺失只 warn，引擎照常装配）。
PRODUCT = ["dict.qj", "english.qj", "dicts/idioms.qj"]
SAMPLE = ["dict.tsv", "glossary-en.tsv", "english.tsv"]
ALWAYS = ["emoji-zh.tsv", "emoji-en.tsv"]
# 手写识别模型（ochwpro，assets/handwriting，转换脚本 tools/ochw-convert）只 3.3 MB，随包开箱即用；
# 没转出来就跳过，手写面板提示「模型未就绪」，入口不灰（docs/design/harmony-handwriting.md）
HANDWRITING = ["handwriting/ochw_model_fp16.safetensors", "handwriting/char_index.json"]
# 随包大资源的压缩包缓存：sha256 核对通过后解开成品放 resfile/data。
# 来源：词库/模型缓存跑 tools/release/data-fetch.sh 取（target/release-data/），
# 语音模型 tar.bz2 放 model/downloads/（仓库 .gitignore 已忽略 /model）。
BUNDLED = [
    ("target/release-data/dicts/general-v1.0.1.qjz", "dicts/general.qj", "gz",
     "d42ec2a20193396aaa967b1f2e05e31dfbc5bac790465b6464b975f4e439672b"),
    ("target/release-data/dicts/glossary-en-v1.0.0.qjz", "glossary-en.qj", "gz",
     "17f0b54d167736593373555686fa06a157e3af87d7b55b73e339a587cc70d80f"),
    ("target/release-data/dicts/glossary-zh-v1.0.0.qjz", "glossary-zh.qj", "gz",
     "d609ecb78ab1694d0f693b17e1a3e9a2b2b358957d1e165208d3edbc376c3a45"),
    ("target/release-data/models/lm-v1.0.0.tar.gz", "lm.qj", "targz",
     "34c7e5f95874726de7fa4e1808e140083266facf00fe1dc3c391427d4538ea7f"),
    ("model/downloads/sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2",
     "models/asr/480ms", "tarbz2",
     "fa5f63d618e5a01526e275a358bb7772e403f84808a4769fba52cffd8160bf74"),
]
# 语音模型 tar.bz2 里运行需要的文件（与 Rust assets.rs 的 NEEDED 一致；test_* 与 README 不带）
ASR_FILES = ["encoder.int8.onnx", "decoder.onnx", "joiner.int8.onnx", "tokens.txt", "bpe.model"]


def copy_into(source: Path, rel: str, target_rel: str | None = None) -> None:
    origin = source / rel
    if not origin.is_file():
        sys.exit(f"{origin} 缺失；先跑 tools/release/data-fetch.sh 或检查 assets/")
    target = DATA / (target_rel or rel)
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(origin, target)


def verify_sha(origin: Path, sha: str) -> None:
    hasher = hashlib.sha256()
    with origin.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            hasher.update(chunk)
    got = hasher.hexdigest()
    if got != sha:
        sys.exit(f"{origin} SHA-256 不匹配，期望 {sha}，实际 {got}（缓存坏了就重下或重跑 data-fetch.sh）")


def extract_bundled() -> None:
    """随包大资源：核对 SHA-256 后解开成品放 resfile/data（安装时系统自动解出，运行时只读直用）。"""
    for src_rel, dst_rel, kind, sha in BUNDLED:
        origin = ROOT / src_rel
        if not origin.is_file():
            hint = "先跑 tools/release/data-fetch.sh 取词库与语言模型" \
                if src_rel.startswith("target/") \
                else "语音模型 tar.bz2 放到 model/downloads/（下载地址见 docs/notes/ohos-ondemand-downloads.md）"
            sys.exit(f"{origin} 缺失；{hint}")
        verify_sha(origin, sha)
        target = DATA / dst_rel
        if kind == "gz":
            # .qjz 就是 gzip 的 .qj
            with gzip.open(origin, "rb") as src, target.open("wb") as dst:
                shutil.copyfileobj(src, dst, 1 << 20)
        elif kind == "targz":
            with tarfile.open(origin, "r:gz") as tf:
                member = next(m for m in tf.getmembers() if m.name.endswith("lm.qj"))
                with tf.extractfile(member) as src, target.open("wb") as dst:
                    shutil.copyfileobj(src, dst, 1 << 20)
        elif kind == "tarbz2":
            target.mkdir(parents=True, exist_ok=True)
            with tarfile.open(origin, "r:bz2") as tf:
                wanted = set(ASR_FILES)
                for member in tf.getmembers():
                    if member.name.rsplit("/", 1)[-1] in wanted:
                        with tf.extractfile(member) as src, (target / member.name.rsplit("/", 1)[-1]).open("wb") as dst:
                            shutil.copyfileobj(src, dst, 1 << 20)
            missing = [n for n in ASR_FILES if not (target / n).is_file()]
            if missing:
                sys.exit(f"{origin} 解包缺 {missing}")
        else:
            sys.exit(f"未知的解包方式：{kind}")
        print(f"  {src_rel} → resfile/data/{dst_rel}")


def main() -> int:
    generated = (GENERATED / "dict.qj").is_file()
    DATA.mkdir(parents=True, exist_ok=True)
    # 清掉上次 stage 留下的、不再随包的文件。入库的样例 dict.tsv / english.tsv 要留着（.gitignore 里 ! 保留）。
    keep = {"dict.tsv", "english.tsv"}
    stuck: list[str] = []
    for stale in sorted(DATA.rglob("*"), reverse=True):
        if stale.is_file() and stale.name not in keep:
            try:
                stale.unlink()
            except OSError as e:
                # IDE（DevEco）开着工程时会锁住 resfile 里的数据文件，删不掉。
                # 记下来最后提示：这些文件仍留在 resfile 里，会被打进包，先关 IDE 再跑。
                stuck.append(f"{stale.relative_to(DATA)}（{e.strerror or e}）")
        elif stale.is_dir() and not any(stale.iterdir()):
            try:
                stale.rmdir()
            except OSError:
                pass
    if stuck:
        sys.exit("这些旧数据在 resfile 里删不掉（多半是 DevEco 开着工程锁着文件），"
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
    extract_bundled()
    manifest = {p.relative_to(DATA).as_posix(): p.stat().st_size
                for p in sorted(DATA.rglob("*")) if p.is_file() and p.name not in keep}
    total = sum(manifest.values())
    print(f"随包数据 {len(manifest)} 个文件，共 {total / 1048576:.1f} MB：\n  " + "\n  ".join(manifest))
    return 0


if __name__ == "__main__":
    sys.exit(main())
