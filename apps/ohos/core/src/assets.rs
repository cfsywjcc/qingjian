//! 按需下载资源的校验 / 解压 / 安装：ArkTS 把下载好的原始文件交给这里，按 kind 解开落到 data_dir，
//! 并回报安装状态给设置页。放在 Rust 侧是因为解压与 SHA-256 都有现成依赖（gzip / tar / bzip2 / sha2），
//! ArkTS 侧没有这些能力，也不该把上百 MB 的数据在 JS 堆里搬一遍。
//!
//! 四类资源的目标路径都在 data_dir 下，与随包数据同构，引擎装配按同样的名字找：
//!   dict        → dicts/general.qj       （.qjz 是 gzip，解开就是 .qj）
//!   glossary    → glossary-en.qj         （英文释义表，同样是 gzip 的 .qjz）
//!   glossary-zh → glossary-zh.qj         （中文释义表，输入英文单词时的中文意思）
//!   lm          → lm.qj                  （tar.gz 里取 lm.qj）
//!   handwriting → handwriting/*.safetensors + char_index.json（已是成品，直接拷）
//!   asr         → models/asr/<tier>/     （tar.bz2 里取六个运行文件）
//!   bundle      → data_dir/<dest>        （随包数据：安装包里是 gzip 的 .qjz，首启解回真文件）
//! 交互只有一个 C ABI（`qj_asset`），命令写在 JSON 里，返回 JSON；ArkTS 侧见 Native.asset() / AssetDownloadSettings.ets。

use std::collections::HashMap;
use std::ffi::c_char;
use std::fs::File;
use std::io::{BufReader, BufWriter, Read, Write};
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{LazyLock, Mutex};

use sha2::{Digest, Sha256};
use tar::Archive;

use crate::out::{c_str, catch, json_result, to_ptr};

/// 单份资源在设置页上的展示与状态。字段与 ArkTS 侧 ResourceState 对齐。
#[derive(serde::Serialize)]
struct AssetState {
    installed: bool,
    bytes: u64,
    label: String,
}

/// 从 tar / tar.gz / tar.bz2 里安全取出一项：拒绝绝对路径与 `..`，复制到 target，返回写入字节数。
/// 只按文件名匹配（忽略归档里的目录前缀），与 models-fetch.py 的 member() 一致。
fn extract_named<R: Read>(
    archive: &mut Archive<R>,
    wanted: &str,
    target: &Path,
) -> std::io::Result<u64> {
    for entry in archive.entries()? {
        let mut entry = entry?;
        let path = entry.path()?;
        if !entry.header().entry_type().is_file() {
            continue;
        }
        // 归档项只取 basename 比对；顺手挡住 ../ 之类的路径穿越（恶意自定义链接可能塞这种包）
        let name = path.file_name().and_then(|s| s.to_str()).unwrap_or("");
        if name != wanted {
            continue;
        }
        let mut file = BufWriter::new(File::create(target)?);
        let copied = std::io::copy(&mut entry, &mut file)?;
        file.flush()?;
        return Ok(copied);
    }
    Err(std::io::Error::new(
        std::io::ErrorKind::NotFound,
        format!("{wanted} not found in archive"),
    ))
}

/// 校验原始文件 SHA-256；`expected` 为空串表示跳过（自定义链接场景没有可信哈希）。
fn check_sha256(path: &Path, expected: &str) -> Result<(), String> {
    if expected.is_empty() {
        return Ok(());
    }
    let file = File::open(path).map_err(|e| format!("读不到下载文件：{e}"))?;
    let mut reader = BufReader::new(file);
    let mut buf = [0u8; 1 << 20];
    let mut hasher = Sha256::new();
    loop {
        let n = reader
            .read(&mut buf)
            .map_err(|e| format!("读下载文件失败：{e}"))?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    let got = format!("{:x}", hasher.finalize());
    if got != expected.to_ascii_lowercase() {
        return Err(format!("SHA-256 不匹配，期望 {expected}，实际 {got}"));
    }
    Ok(())
}

/// 目标路径必须是 data_dir 之下的相对子路径；挡住 `..` 与绝对路径，别让自定义链接的包写到沙箱外。
fn safe_target(data_dir: &Path, rel: &str) -> Result<PathBuf, String> {
    let rel = Path::new(rel);
    if rel.is_absolute() || rel.components().any(|c| !matches!(c, Component::Normal(_))) {
        return Err(format!("非法目标路径：{rel:?}"));
    }
    Ok(data_dir.join(rel))
}

/// 把一个 gzip 文件解成单个目标文件：先写 `.installing` 临时名再改名，
/// 解压中途失败不会留下半截目标（内核 mmap 到残缺文件会崩）。
fn gunzip_single(source: &Path, target: &Path) -> Result<u64, String> {
    if let Some(parent) = target.parent() {
        std::fs::create_dir_all(parent).map_err(|e| format!("建目录失败：{e}"))?;
    }
    let tmp = target.with_extension("installing");
    let input = BufReader::new(File::open(source).map_err(|e| format!("打开失败：{e}"))?);
    let mut decoder = flate2::read::GzDecoder::new(input);
    let mut file = BufWriter::new(File::create(&tmp).map_err(|e| format!("写入失败：{e}"))?);
    let n = std::io::copy(&mut decoder, &mut file).map_err(|e| {
        let _ = std::fs::remove_file(&tmp);
        format!("解压失败：{e}")
    })?;
    file.flush().map_err(|e| format!("写入失败：{e}"))?;
    drop(file);
    std::fs::rename(&tmp, target).map_err(|e| format!("落盘失败：{e}"))?;
    Ok(n)
}

/// 安装一份资源。`kind` 决定解压方式，`src` 是 ArkTS 下载好的文件路径，`data_dir` 是资源根目录，
/// `tier` 只对 asr 有意义（160ms / 480ms），`expected_sha256` 为空时跳过校验。
fn install(
    kind: &str,
    src: &str,
    data_dir: &str,
    tier: &str,
    dest: &str,
    expected_sha256: &str,
) -> Result<String, String> {
    let source = Path::new(src);
    if !source.is_file() {
        return Err(format!("下载文件不存在：{src}"));
    }
    check_sha256(source, expected_sha256)?;
    let root = Path::new(data_dir);

    match kind {
        // 随包数据：安装包里放的是 gzip 过的 .qjz，首启（随包清单变了）解回 data_dir/dest 的真文件，
        // 内核才能 mmap。dest 由调用方给（dict.qjz → dict.qj），压缩态让安装包小一半多。
        "bundle" => {
            if dest.is_empty() {
                return Err("bundle 要指定 dest".to_string());
            }
            let target = safe_target(root, dest)?;
            if let Some(parent) = target.parent() {
                std::fs::create_dir_all(parent).map_err(|e| format!("建目录失败：{e}"))?;
            }
            let tmp = safe_target(root, &format!(".{dest}.booting"))?;
            let input = BufReader::new(File::open(source).map_err(|e| format!("打开失败：{e}"))?);
            let mut decoder = flate2::read::GzDecoder::new(input);
            let mut file =
                BufWriter::new(File::create(&tmp).map_err(|e| format!("写入失败：{e}"))?);
            let n = std::io::copy(&mut decoder, &mut file).map_err(|e| {
                let _ = std::fs::remove_file(&tmp);
                format!("解压失败：{e}")
            })?;
            file.flush().map_err(|e| format!("写入失败：{e}"))?;
            drop(file);
            std::fs::rename(&tmp, &target).map_err(|e| format!("落盘失败：{e}"))?;
            Ok(format!("{dest} 已解包（{n} 字节）"))
        }
        "dict" => {
            // general.qjz 就是 gzip 压的 general.qj，解开直接落到 dicts/
            let target = safe_target(root, "dicts/general.qj")?;
            let n = gunzip_single(source, &target)?;
            Ok(format!("通用扩展词库已安装（{n} 字节）"))
        }
        // 英文释义表（中↔英互译）：词库仓库的 glossary-en.qjz 同样是 gzip，解开落 data_dir 顶层，
        // 内核 packed_or_tsv(data_dir, "glossary-en") 就能找到。缺失只少英文释义，引擎照常装配
        // （assembly.rs 里 glossary 加载失败只 warn），所以可以安全地不随包。
        "glossary" => {
            let target = safe_target(root, "glossary-en.qj")?;
            let n = gunzip_single(source, &target)?;
            Ok(format!("英文释义表已安装（{n} 字节）"))
        }
        // 中文释义表：输入英文单词时给中文意思（assembly.rs 的 with_english_translator 用 Language::Chinese
        // 那份）。同规则解到 data_dir 顶层；缺失只少英文词的中文释义，引擎照常装配。
        "glossary-zh" => {
            let target = safe_target(root, "glossary-zh.qj")?;
            let n = gunzip_single(source, &target)?;
            Ok(format!("中文释义表已安装（{n} 字节）"))
        }
        "lm" => {
            let target = safe_target(root, "lm.qj")?;
            let input = BufReader::new(File::open(source).map_err(|e| format!("打开失败：{e}"))?);
            let decoder = flate2::read::GzDecoder::new(input);
            let mut archive = Archive::new(decoder);
            let n = extract_named(&mut archive, "lm.qj", &target)
                .map_err(|e| format!("语言模型解压失败：{e}"))?;
            Ok(format!("语言模型已安装（{n} 字节）"))
        }
        "handwriting" => {
            // 上游给的就是成品：safetensors 与 char_index.json 分别下载，这里只认一个文件，
            // 按它的文件名落到 handwriting/。两个文件都下完才算装好（状态页按文件数判断）。
            let name = source.file_name().and_then(|s| s.to_str()).unwrap_or("");
            if name != "ochw_model_fp16.safetensors" && name != "char_index.json" {
                return Err(format!("手写模型文件名不对：{name}"));
            }
            let target = safe_target(root, &format!("handwriting/{name}"))?;
            if let Some(parent) = target.parent() {
                std::fs::create_dir_all(parent).map_err(|e| format!("建目录失败：{e}"))?;
            }
            std::fs::copy(source, &target).map_err(|e| format!("拷贝失败：{e}"))?;
            Ok(format!("{name} 已安装"))
        }
        "asr" => {
            // tar.bz2：只取运行需要的六个文件，跳过 test_* 与 README。档位分目录，切档不互相覆盖。
            if tier != "160ms" && tier != "480ms" {
                return Err(format!("未知语音模型档位：{tier}"));
            }
            let dir = safe_target(root, &format!("models/asr/{tier}"))?;
            let tmp = safe_target(root, &format!("models/asr/.{tier}.installing"))?;
            let _ = std::fs::remove_dir_all(&tmp);
            std::fs::create_dir_all(&tmp).map_err(|e| format!("建目录失败：{e}"))?;
            // 归档里还有 test_onnx.py / test_wavs / README，运行用不上，只取这五个
            const NEEDED: [&str; 5] = [
                "encoder.int8.onnx",
                "decoder.onnx",
                "joiner.int8.onnx",
                "tokens.txt",
                "bpe.model",
            ];
            let input = BufReader::new(File::open(source).map_err(|e| format!("打开失败：{e}"))?);
            let decoder = bzip2::read::BzDecoder::new(input);
            let mut archive = Archive::new(decoder);
            // tar crate 只允许在归档开头调一次 entries()：单次遍历，按 basename 一次收齐五个文件。
            let result = (|| -> Result<usize, String> {
                let entries = archive
                    .entries()
                    .map_err(|e| format!("语音模型解包失败：{e}"))?;
                let mut found = [false; NEEDED.len()];
                for entry in entries {
                    let mut entry = entry.map_err(|e| format!("语音模型解包失败：{e}"))?;
                    if !entry.header().entry_type().is_file() {
                        continue;
                    }
                    let path = entry
                        .path()
                        .map_err(|e| format!("语音模型解包失败：{e}"))?;
                    let name = path.file_name().and_then(|s| s.to_str()).unwrap_or("");
                    let Some(index) = NEEDED.iter().position(|wanted| *wanted == name) else {
                        continue;
                    };
                    if found[index] {
                        continue;
                    }
                    let target = tmp.join(NEEDED[index]);
                    let mut file =
                        BufWriter::new(File::create(&target).map_err(|e| format!("写入失败：{e}"))?);
                    std::io::copy(&mut entry, &mut file).map_err(|e| format!("解压失败：{e}"))?;
                    file.flush().map_err(|e| format!("写入失败：{e}"))?;
                    found[index] = true;
                }
                for (index, present) in found.iter().enumerate() {
                    if !present {
                        return Err(format!("语音模型缺 {}", NEEDED[index]));
                    }
                }
                Ok(found.iter().filter(|present| **present).count())
            })();
            let got = match result {
                Ok(got) => got,
                Err(message) => {
                    let _ = std::fs::remove_dir_all(&tmp);
                    return Err(message);
                }
            };
            let _ = std::fs::remove_dir_all(&dir);
            std::fs::rename(&tmp, &dir).map_err(|e| format!("安装失败：{e}"))?;
            Ok(format!("语音模型 {tier} 已安装（{got} 个文件）"))
        }
        other => Err(format!("未知资源类型：{other}")),
    }
}

/// 是否已安装：dict / lm 看文件存在且非空，handwriting 要两个文件齐，asr 看档位目录里有编码器。
fn state(kind: &str, data_dir: &str, tier: &str) -> Result<AssetState, String> {
    let root = Path::new(data_dir);
    let (rel, label): (&str, &str) = match kind {
        "dict" => ("dicts/general.qj", "通用扩展词库"),
        "glossary" => ("glossary-en.qj", "英文释义表"),
        "glossary-zh" => ("glossary-zh.qj", "中文释义表"),
        "lm" => ("lm.qj", "语言模型"),
        "handwriting" => ("handwriting", "手写模型"),
        "asr" => ("models/asr", "语音模型"),
        other => return Err(format!("未知资源类型：{other}")),
    };
    let path = root.join(rel);
    let installed = match kind {
        "dict" | "glossary" | "glossary-zh" | "lm" => std::fs::metadata(&path)
            .map(|m| m.len() > 0)
            .unwrap_or(false),
        "handwriting" => ["ochw_model_fp16.safetensors", "char_index.json"]
            .iter()
            .all(|n| {
                std::fs::metadata(root.join("handwriting").join(n))
                    .map(|m| m.len() > 0)
                    .unwrap_or(false)
            }),
        "asr" => std::fs::metadata(root.join("models/asr").join(tier).join("encoder.int8.onnx"))
            .map(|m| m.len() > 0)
            .unwrap_or(false),
        _ => false,
    };
    Ok(AssetState {
        installed,
        bytes: 0,
        label: label.to_string(),
    })
}

/// 删除一份已安装资源（设置页的「删除」）。asr 按档位删，其它按固定路径删。
fn remove(kind: &str, data_dir: &str, tier: &str) -> Result<String, String> {
    let root = Path::new(data_dir);
    let result = match kind {
        "dict" => std::fs::remove_file(root.join("dicts/general.qj")).map_err(|e| e.to_string()),
        "glossary" => std::fs::remove_file(root.join("glossary-en.qj")).map_err(|e| e.to_string()),
        "glossary-zh" => {
            std::fs::remove_file(root.join("glossary-zh.qj")).map_err(|e| e.to_string())
        }
        "lm" => std::fs::remove_file(root.join("lm.qj")).map_err(|e| e.to_string()),
        "handwriting" => {
            let dir = root.join("handwriting");
            let _ = std::fs::remove_file(dir.join("ochw_model_fp16.safetensors"));
            std::fs::remove_file(dir.join("char_index.json")).map_err(|e| e.to_string())
        }
        "asr" => {
            if tier != "160ms" && tier != "480ms" {
                return Err(format!("未知语音模型档位：{tier}"));
            }
            std::fs::remove_dir_all(root.join("models/asr").join(tier)).map_err(|e| e.to_string())
        }
        other => return Err(format!("未知资源类型：{other}")),
    };
    result.map(|_| "已删除".to_string())
}

/// 资源请求 JSON（ArkTS 的 AssetRequest）：`op` 取 install / status / remove，其余字段按 op 读。
#[derive(serde::Deserialize)]
struct Request {
    op: String,
    #[serde(default)]
    kind: String,
    #[serde(default)]
    src: String,
    #[serde(default)]
    data_dir: String,
    #[serde(default)]
    tier: String,
    #[serde(default)]
    sha256: String,
    #[serde(default)]
    dest: String,
}

/// 同步出口：命令 JSON 里 `op` 取 install / status / remove。
/// 返回 `{ok:bool,message:string,state?:AssetState}`；异常在 catch 里兜住，不会 panic 过 FFI。
#[unsafe(no_mangle)]
pub extern "C" fn qj_asset(request: *const c_char) -> *mut c_char {
    let json = catch(|| {
        let request = c_str(request)?;
        let req: Request = serde_json::from_str(&request).ok()?;
        let result = match req.op.as_str() {
            "install" => install(
                &req.kind,
                &req.src,
                &req.data_dir,
                &req.tier,
                &req.dest,
                &req.sha256,
            )
            .map(|message| json_result(true, &message, None::<()>)),
            "status" => {
                state(&req.kind, &req.data_dir, &req.tier).map(|s| json_result(true, "", Some(s)))
            }
            "remove" => remove(&req.kind, &req.data_dir, &req.tier)
                .map(|message| json_result(true, &message, None::<()>)),
            _ => Err(format!("未知操作：{}", req.op)),
        };
        Some(result.unwrap_or_else(|e| json_result(false, &e, None::<()>)))
    })
    .flatten();
    json.map(to_ptr).unwrap_or(std::ptr::null_mut())
}

/// 后台安装任务：`None` 是还在跑，`Some((ok, message))` 是结果。
type JobState = Option<(bool, String)>;

static JOBS: LazyLock<Mutex<HashMap<i64, JobState>>> = LazyLock::new(|| Mutex::new(HashMap::new()));
static NEXT_JOB: AtomicI64 = AtomicI64::new(1);

/// 异步安装：语音模型解包 134 MB 的 tar.bz2 要十几秒，不能堵住 ArkTS 主线程（会触发 APP_FREEZE）。
/// 立刻返回任务号（>0），后台线程跑 [`install`]，壳轮询 [`qj_asset_install_poll`] 取结果。
#[unsafe(no_mangle)]
pub extern "C" fn qj_asset_install_async(request: *const c_char) -> i64 {
    let parsed = catch(|| {
        let text = c_str(request)?;
        let req: Request = serde_json::from_str(&text).ok()?;
        Some(req)
    })
    .flatten();
    let Some(req) = parsed else {
        return 0;
    };
    let job = NEXT_JOB.fetch_add(1, Ordering::Relaxed);
    if let Ok(mut jobs) = JOBS.lock() {
        jobs.insert(job, None);
    } else {
        return 0;
    }
    let spawned = std::thread::Builder::new()
        .name("qingjian-asset".to_owned())
        .spawn(move || {
            let outcome = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                install(
                    &req.kind,
                    &req.src,
                    &req.data_dir,
                    &req.tier,
                    &req.dest,
                    &req.sha256,
                )
            }))
            .unwrap_or_else(|_| Err("安装线程异常退出".to_owned()));
            let result = match outcome {
                Ok(message) => (true, message),
                Err(message) => (false, message),
            };
            let mut jobs = JOBS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
            if let Some(slot) = jobs.get_mut(&job) {
                *slot = Some(result);
            }
        });
    if spawned.is_err() {
        if let Ok(mut jobs) = JOBS.lock() {
            jobs.remove(&job);
        }
        return 0;
    }
    job
}

/// 查后台安装任务：还在跑返回 null 指针，跑完返回 `{ok,message}` 并清掉任务记录。
#[unsafe(no_mangle)]
pub extern "C" fn qj_asset_install_poll(job: i64) -> *mut c_char {
    let payload = catch(|| {
        let mut jobs = JOBS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        let state = jobs.get(&job).cloned();
        match state {
            None => Some(json_result(
                false,
                &format!("安装任务 {job} 不存在"),
                None::<()>,
            )),
            Some(None) => None,
            Some(Some((ok, message))) => {
                jobs.remove(&job);
                Some(json_result(ok, &message, None::<()>))
            }
        }
    })
    .flatten();
    payload.map(to_ptr).unwrap_or(std::ptr::null_mut())
}
