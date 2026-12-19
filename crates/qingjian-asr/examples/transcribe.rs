//! 本地语音识别的命令行对拍工具（Windows / 开发机用）：
//! `cargo run -p qingjian-asr --example transcribe -- <模型目录> <onnxruntime 动态库或 -> <16k 单声道 wav>...`
//! 以 100 ms 一截流式喂给 [`qingjian_asr::LocalTranscriber`]，打印中间结果变化与最终文字。

use std::path::PathBuf;
use std::time::{Duration, Instant};

use qingjian_asr::{LocalConfig, LocalTranscriber, wait_loaded};
use qingjian_core::{Transcriber, TranscriptEvent};

fn read_wav(path: &PathBuf) -> Result<Vec<i16>, String> {
    let bytes = std::fs::read(path).map_err(|error| error.to_string())?;
    if bytes.len() < 12 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return Err("not a wav file".to_owned());
    }
    let mut pos = 12;
    let mut channels = 0u16;
    let mut rate = 0u32;
    let mut bits = 0u16;
    let mut data: Option<&[u8]> = None;
    while pos + 8 <= bytes.len() {
        let id = &bytes[pos..pos + 4];
        let len = u32::from_le_bytes(bytes[pos + 4..pos + 8].try_into().unwrap()) as usize;
        let body = &bytes[pos + 8..(pos + 8 + len).min(bytes.len())];
        match id {
            b"fmt " => {
                channels = u16::from_le_bytes(body[2..4].try_into().unwrap());
                rate = u32::from_le_bytes(body[4..8].try_into().unwrap());
                bits = u16::from_le_bytes(body[14..16].try_into().unwrap());
            }
            b"data" => data = Some(body),
            _ => {}
        }
        pos += 8 + len + (len & 1);
    }
    if channels != 1 || rate != 16_000 || bits != 16 {
        return Err(format!(
            "expect 16 kHz mono 16-bit, got rate={rate} channels={channels} bits={bits}"
        ));
    }
    let body = data.ok_or("no data chunk")?;
    Ok(body
        .chunks_exact(2)
        .map(|pair| i16::from_le_bytes([pair[0], pair[1]]))
        .collect())
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.len() < 3 {
        eprintln!("usage: transcribe <model_dir> <runtime_lib or -> <wav>...");
        std::process::exit(2);
    }
    let model_dir = PathBuf::from(&args[0]);
    let runtime = if args[1] == "-" {
        None
    } else {
        Some(PathBuf::from(&args[1]))
    };
    let mut config = LocalConfig::new(model_dir);
    config.runtime_lib = runtime;
    config.threads = 2;

    let started = Instant::now();
    let mut transcriber = LocalTranscriber::new(config);
    if !wait_loaded(&transcriber, Duration::from_secs(30)) || !transcriber.available() {
        eprintln!("model did not load within 30 s");
        std::process::exit(1);
    }
    println!("loaded in {:?}", started.elapsed());

    for wav in &args[2..] {
        let samples = match read_wav(&PathBuf::from(wav)) {
            Ok(samples) => samples,
            Err(error) => {
                eprintln!("{wav}: {error}");
                continue;
            }
        };
        let begin = Instant::now();
        transcriber.start(16_000);
        let mut partials = 0usize;
        let mut final_text = None;
        for (index, chunk) in samples.chunks(1600).enumerate() {
            transcriber.feed(chunk);
            if index % 5 == 4 {
                std::thread::sleep(Duration::from_millis(10));
            }
            while let Some(event) = transcriber.poll() {
                match event {
                    TranscriptEvent::Partial(text) => {
                        partials += 1;
                        println!("  partial[{partials}]: {text}");
                    }
                    TranscriptEvent::Final(text) => final_text = Some(text),
                    TranscriptEvent::Error(error) => eprintln!("  error: {error}"),
                }
            }
        }
        transcriber.finish();
        let deadline = Instant::now() + Duration::from_secs(30);
        while final_text.is_none() && Instant::now() < deadline {
            match transcriber.poll() {
                Some(TranscriptEvent::Final(text)) => final_text = Some(text),
                Some(TranscriptEvent::Error(error)) => {
                    eprintln!("  error: {error}");
                    break;
                }
                Some(TranscriptEvent::Partial(text)) => println!("  partial: {text}"),
                None => std::thread::sleep(Duration::from_millis(5)),
            }
        }
        println!(
            "{} => {} (elapsed {:?}, partials {partials})",
            wav,
            final_text.unwrap_or_else(|| "<none>".to_owned()),
            begin.elapsed()
        );
    }
}
