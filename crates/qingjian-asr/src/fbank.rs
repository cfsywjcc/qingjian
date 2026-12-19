//! Kaldi 兼容的 80 维 log-mel fbank，参数取上游 `test_onnx.py` 里 kaldi-native-fbank 的缺省值
//! （16 kHz、25 ms 帧、10 ms 步长、Povey 窗、snip_edges=false、无 dither、20 Hz–Nyquist、Kaldi mel 刻度、
//! log 前按 f32::EPSILON 兜底）。
//! 逐帧输出与 kaldi-native-fbank 的 `OnlineFbank` 对齐，流式喂波形时只算已经能算的帧，收尾时算反射补齐的余帧。

use std::f64::consts::PI;

use crate::FEATURE_DIM;

const SAMPLE_RATE: f32 = 16_000.0;
const FRAME_SHIFT: usize = 160;
const FRAME_LENGTH: usize = 400;
const FFT_SIZE: usize = 512;
const NYQUIST: f32 = SAMPLE_RATE / 2.0;
const LOW_FREQ: f32 = 20.0;
const PREEMPH: f32 = 0.97;

/// 一帧 log-mel 特征。
pub type Frame = [f32; FEATURE_DIM];

/// 流式 fbank：喂 i16 PCM（16 kHz 单声道），随时取已算好的帧。
pub struct Fbank {
    samples: Vec<f32>,
    frames: Vec<Frame>,
    finished: bool,
    window: [f32; FRAME_LENGTH],
    mel_banks: Vec<MelBank>,
    cos: Vec<f32>,
    sin: Vec<f32>,
    rev: Vec<usize>,
}

struct MelBank {
    first: usize,
    weights: Vec<f32>,
}

impl Fbank {
    pub fn new() -> Self {
        let (cos, sin) = twiddles();
        Self {
            samples: Vec::new(),
            frames: Vec::new(),
            finished: false,
            window: povey_window(),
            mel_banks: mel_banks(),
            cos,
            sin,
            rev: bit_reverse(),
        }
    }

    /// 追加一截单声道 16 位 PCM（转成 [-1, 1] 的浮点，与 sherpa-onnx 的 normalize_samples 一致）。
    pub fn push_i16(&mut self, samples: &[i16]) {
        if self.finished || samples.is_empty() {
            return;
        }
        self.samples
            .extend(samples.iter().map(|&s| f32::from(s) / 32768.0));
        self.compute(false);
    }

    /// 录音结束：把反射补齐的余帧算出来，之后不再接受波形。
    pub fn finish(&mut self) {
        if self.finished {
            return;
        }
        self.finished = true;
        self.compute(true);
    }

    pub fn num_frames(&self) -> usize {
        self.frames.len()
    }

    pub fn frame(&self, index: usize) -> &Frame {
        &self.frames[index]
    }

    fn compute(&mut self, flush: bool) {
        let target = num_frames(self.samples.len(), flush);
        while self.frames.len() < target {
            let index = self.frames.len();
            self.frames.push(self.compute_frame(index));
        }
    }

    fn compute_frame(&self, frame: usize) -> Frame {
        let n = self.samples.len() as i64;
        let start = frame as i64 * FRAME_SHIFT as i64 + (FRAME_SHIFT / 2) as i64
            - (FRAME_LENGTH / 2) as i64;
        let mut window = [0.0f32; FRAME_LENGTH];
        for (s, slot) in window.iter_mut().enumerate() {
            let mut index = start + s as i64;
            while index < 0 || index >= n {
                if index < 0 {
                    index = -index - 1;
                } else {
                    index = 2 * n - 1 - index;
                }
            }
            *slot = self.samples[index as usize];
        }

        // 去直流 → 预加重（从后往前，原位覆盖）→ 乘窗。
        let mean = window.iter().sum::<f32>() / FRAME_LENGTH as f32;
        for value in &mut window {
            *value -= mean;
        }
        for i in (1..FRAME_LENGTH).rev() {
            window[i] -= PREEMPH * window[i - 1];
        }
        window[0] -= PREEMPH * window[0];
        for (value, w) in window.iter_mut().zip(self.window.iter()) {
            *value *= w;
        }

        // 补零到 512 点做实数 FFT，取前半功率谱（Kaldi 只用到 0..256，Nyquist 不进 mel）。
        let mut re = [0.0f32; FFT_SIZE];
        let mut im = [0.0f32; FFT_SIZE];
        re[..FRAME_LENGTH].copy_from_slice(&window);
        fft(&mut re, &mut im, &self.rev, &self.cos, &self.sin);
        let mut power = [0.0f32; FFT_SIZE / 2];
        for i in 0..FFT_SIZE / 2 {
            power[i] = re[i] * re[i] + im[i] * im[i];
        }

        let mut features = [0.0f32; FEATURE_DIM];
        for (out, bank) in features.iter_mut().zip(self.mel_banks.iter()) {
            let mut energy = 0.0f32;
            for (k, weight) in bank.weights.iter().enumerate() {
                energy += weight * power[bank.first + k];
            }
            *out = energy.max(f32::EPSILON).ln();
        }
        features
    }
}

/// Kaldi `NumFrames`（snip_edges=false）：`flush=false` 时只算没越过数据尾的帧，`flush=true` 按四舍五入算总帧数。
fn num_frames(num_samples: usize, flush: bool) -> usize {
    let num_samples = num_samples as i64;
    let mut frames = (num_samples + (FRAME_SHIFT / 2) as i64) / FRAME_SHIFT as i64;
    if flush {
        return frames.max(0) as usize;
    }
    if frames > 0 {
        let mut end = first_sample_of_frame(frames - 1) + FRAME_LENGTH as i64;
        while frames > 0 && end > num_samples {
            frames -= 1;
            end -= FRAME_SHIFT as i64;
        }
    }
    frames.max(0) as usize
}

fn first_sample_of_frame(frame: i64) -> i64 {
    frame * FRAME_SHIFT as i64 + (FRAME_SHIFT / 2) as i64 - (FRAME_LENGTH / 2) as i64
}

/// Povey 窗：`(0.5 - 0.5·cos(2πi/(N-1)))^0.85`，与 kaldi-native-fbank 一样用双精度算再转 f32。
fn povey_window() -> [f32; FRAME_LENGTH] {
    let a = 2.0 * PI / (FRAME_LENGTH - 1) as f64;
    let mut window = [0.0f32; FRAME_LENGTH];
    for (i, slot) in window.iter_mut().enumerate() {
        *slot = (0.5 - 0.5 * (a * i as f64).cos()).powf(0.85) as f32;
    }
    window
}

fn mel_scale(freq: f32) -> f32 {
    1127.0f32 * (1.0f32 + freq / 700.0f32).ln()
}

/// Kaldi 三角 mel 滤波器组（vtln=1，20 Hz–Nyquist，共 80 个）。
fn mel_banks() -> Vec<MelBank> {
    let high_freq = NYQUIST;
    let fft_bin_width = SAMPLE_RATE / FFT_SIZE as f32;
    let mel_low = mel_scale(LOW_FREQ);
    let mel_high = mel_scale(high_freq);
    let delta = (mel_high - mel_low) / (FEATURE_DIM + 1) as f32;
    let mut banks = Vec::with_capacity(FEATURE_DIM);
    for bin in 0..FEATURE_DIM {
        let left = mel_low + bin as f32 * delta;
        let center = mel_low + (bin + 1) as f32 * delta;
        let right = mel_low + (bin + 2) as f32 * delta;
        let mut first = FFT_SIZE / 2;
        let mut weights: Vec<f32> = Vec::new();
        for i in 0..FFT_SIZE / 2 {
            let mel = mel_scale(fft_bin_width * i as f32);
            if mel > left && mel < right {
                let weight = if mel <= center {
                    (mel - left) / (center - left)
                } else {
                    (right - mel) / (right - center)
                };
                if weights.is_empty() {
                    first = i;
                }
                weights.push(weight);
            }
        }
        banks.push(MelBank { first, weights });
    }
    banks
}

fn twiddles() -> (Vec<f32>, Vec<f32>) {
    let half = FFT_SIZE / 2;
    let mut cos = Vec::with_capacity(half);
    let mut sin = Vec::with_capacity(half);
    for k in 0..half {
        let angle = 2.0 * PI * k as f64 / FFT_SIZE as f64;
        cos.push(angle.cos() as f32);
        sin.push(angle.sin() as f32);
    }
    (cos, sin)
}

fn bit_reverse() -> Vec<usize> {
    let bits = FFT_SIZE.trailing_zeros();
    (0..FFT_SIZE)
        .map(|i| i.reverse_bits() >> (usize::BITS - bits))
        .collect()
}

/// 迭代 radix-2 复数 FFT（原位，未归一化，与 KISS FFT 前向一致）。
fn fft(
    re: &mut [f32; FFT_SIZE],
    im: &mut [f32; FFT_SIZE],
    rev: &[usize],
    cos: &[f32],
    sin: &[f32],
) {
    for (i, &j) in rev.iter().enumerate() {
        if i < j {
            re.swap(i, j);
            im.swap(i, j);
        }
    }
    let mut len = 2;
    while len <= FFT_SIZE {
        let half = len / 2;
        let step = FFT_SIZE / len;
        let mut base = 0;
        while base < FFT_SIZE {
            for j in 0..half {
                let w = j * step;
                let wr = cos[w];
                let wi = -sin[w];
                let a = base + j;
                let b = a + half;
                let tr = re[b] * wr - im[b] * wi;
                let ti = re[b] * wi + im[b] * wr;
                re[b] = re[a] - tr;
                im[b] = im[a] - ti;
                re[a] += tr;
                im[a] += ti;
            }
            base += len;
        }
        len <<= 1;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frame_count_matches_kaldi_formula() {
        // 16000 个采样（1 秒）：四舍五入 100 帧；flush=false 时最后一帧越过数据尾被剪掉。
        assert_eq!(num_frames(16_000, true), 100);
        assert_eq!(num_frames(16_000, false), 99);
        assert_eq!(num_frames(0, true), 0);
        // 只有一帧长度以内：收尾后仍有一帧（靠反射补齐）。
        assert_eq!(num_frames(400, true), 3);
        assert_eq!(num_frames(400, false), 1);
    }

    #[test]
    fn push_in_chunks_matches_one_shot() {
        let mut one_shot = Fbank::new();
        let samples: Vec<i16> = (0..8000)
            .map(|i| ((i as f32 * 0.11).sin() * 8000.0) as i16)
            .collect();
        one_shot.push_i16(&samples);
        one_shot.finish();

        let mut chunked = Fbank::new();
        for chunk in samples.chunks(1000) {
            chunked.push_i16(chunk);
        }
        chunked.finish();

        assert_eq!(one_shot.num_frames(), chunked.num_frames());
        for i in 0..one_shot.num_frames() {
            assert_eq!(one_shot.frame(i), chunked.frame(i), "frame {i}");
        }
    }
}
