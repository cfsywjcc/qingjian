#!/usr/bin/env python3
"""下载鸿蒙 arm64 的 ONNX Runtime 1.16.3 动态库（本地语音识别用）。

输出 apps/ohos/third_party/onnxruntime/libonnxruntime.so（不入库，引擎 CMake 链接进 libentry.so，
hvigor 据此把它打进 HAP 的 libs/arm64-v8a/）。来源与校验值见 docs/design/harmony-local-asr.md。

用法：python apps/ohos/scripts/fetch-ort.py
"""

import hashlib
import io
import os
import sys
import urllib.request
import zipfile

URL = "https://hf-mirror.com/csukuangfj/onnxruntime-libs/resolve/main/onnxruntime-ohos-arm64-v8a-1.16.3.zip"
ZIP_SHA256 = "3367a54ef1f1c429d1116540e4e5bca98ff28b6de1603d53f4f73ebc24504b85"
LIB_SHA256 = "f9fd9080a10f2b93323d597225fbaa63d06f93b384bdfdd7285db9a9115fcc2b"
MEMBER = "onnxruntime-ohos-arm64-v8a-1.16.3/lib/libonnxruntime.so"


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def main() -> int:
    here = os.path.dirname(os.path.abspath(__file__))
    out_dir = os.path.normpath(os.path.join(here, "..", "third_party", "onnxruntime"))
    target = os.path.join(out_dir, "libonnxruntime.so")
    if os.path.isfile(target) and sha256(open(target, "rb").read()) == LIB_SHA256:
        print(f"onnxruntime: already present {target}")
        return 0

    print(f"downloading {URL}")
    req = urllib.request.Request(URL, headers={"User-Agent": "qingjian-fetch-ort"})
    with urllib.request.urlopen(req, timeout=120) as response:
        data = response.read()
    got = sha256(data)
    if got != ZIP_SHA256:
        print(f"zip sha256 mismatch: expected {ZIP_SHA256}, got {got}", file=sys.stderr)
        return 1

    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        lib = archive.read(MEMBER)
        if sha256(lib) != LIB_SHA256:
            print("libonnxruntime.so sha256 mismatch", file=sys.stderr)
            return 1
        os.makedirs(out_dir, exist_ok=True)
        tmp = target + ".tmp"
        with open(tmp, "wb") as out:
            out.write(lib)
        os.replace(tmp, target)
        for name in ("LICENSE", "ThirdPartyNotices.txt"):
            try:
                with open(os.path.join(out_dir, name), "wb") as out:
                    out.write(archive.read(f"onnxruntime-ohos-arm64-v8a-1.16.3/{name}"))
            except KeyError:
                pass
    print(f"onnxruntime: installed {target} ({len(lib)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
