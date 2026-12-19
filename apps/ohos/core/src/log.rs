//! tracing 输出到 hilog：鸿蒙没有 `tracing-android` 那样的现成 crate，
//! 直接调 NDK 的 `OH_LOG_Print`（`libhilog_ndk.z.so`，是系统库，不用随包）。
//! 订阅者在 `qj_create` 时装一次；Rust 侧的报错（模型加载、网络）才在 `hdc shell hilog` 里看得见。

use std::io;
use std::sync::Once;

use std::ffi::{CString, c_char};

use tracing_subscriber::fmt::MakeWriter;

/// `LogType`：0 = LOG_APP（应用日志）
const LOG_APP: i32 = 0;
/// `LogLevel`：4 = LOG_INFO；等级已经写在正文里，统一按 INFO 打
const LOG_INFO: i32 = 4;
/// 与 ArkTS / C++ 侧同一个 domain（`0x0000`）
const QINGJIAN_DOMAIN: u32 = 0;
const TAG: &[u8] = b"QingjianRust\0";
const FORMAT: &[u8] = b"%{public}s\0";

#[link(name = "hilog_ndk.z")]
unsafe extern "C" {
    fn OH_LOG_Print(
        log_type: i32,
        level: i32,
        domain: u32,
        tag: *const c_char,
        fmt: *const c_char,
        ...
    ) -> i32;
}

/// 攒到一行再交给 hilog：`tracing-subscriber` 一个事件会分几次 `write`。
#[derive(Default)]
struct HilogWriter {
    line: Vec<u8>,
}

impl io::Write for HilogWriter {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        for &byte in buf {
            if byte == b'\n' {
                self.emit();
            } else {
                self.line.push(byte);
            }
        }
        Ok(buf.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        self.emit();
        Ok(())
    }
}

impl Drop for HilogWriter {
    // `fmt` 层不保证 flush：写完整条事件后就把 writer 丢了，靠 Drop 兜住最后一行
    fn drop(&mut self) {
        self.emit();
    }
}

impl HilogWriter {
    fn emit(&mut self) {
        if self.line.is_empty() {
            return;
        }
        let mut text = String::from_utf8_lossy(&self.line).into_owned();
        self.line.clear();
        text.retain(|ch| ch != '\0');
        if let Ok(message) = CString::new(text) {
            unsafe {
                OH_LOG_Print(
                    LOG_APP,
                    LOG_INFO,
                    QINGJIAN_DOMAIN,
                    TAG.as_ptr().cast(),
                    FORMAT.as_ptr().cast(),
                    message.as_ptr(),
                );
            }
        }
    }
}

struct Hilog;

impl<'a> MakeWriter<'a> for Hilog {
    type Writer = HilogWriter;

    fn make_writer(&'a self) -> HilogWriter {
        HilogWriter::default()
    }
}

static INIT: Once = Once::new();

/// 装 hilog 订阅者（进程内只装一次，重复调用无副作用）。
pub fn init() {
    INIT.call_once(|| {
        let _ = tracing_subscriber::fmt()
            .with_writer(Hilog)
            .with_ansi(false)
            .with_max_level(tracing::Level::INFO)
            .try_init();
    });
}
