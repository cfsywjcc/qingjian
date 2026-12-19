/**
 * 语音录音与识别事件（M6）：AudioCapturer 单声道 16 kHz 16 位 PCM，录音块经 voiceFeed 交
 * Rust 侧识别方；识别事件（partial / final / error）经 pollVoice 轮询取回。
 *
 * 一段识别的状态机：start → recording → finish() 进入收尾（停麦但继续轮询直到 final/error，
 * 超时用最后一次 partial 兜底）或 cancel() 直接丢掉。active 为真就是「有语音输入待上屏」：
 * 删除键 / 撤回键、长按空格临时语音都看它。start/finish/cancel 都带会话 token，异步回调作废。
 */
import { audio } from '@kit.AudioKit';
import { ImeEngine } from './ImeEngine';

/** 识别事件回调：kind 是 partial / final / error，text 是文字或错误提示 */
export type VoiceCallback = (kind: string, text: string) => void;

const POLL_MS: number = 100;
/** finish 后等最终结果的兜底时长：超时把最后一次 partial 当最终结果 */
const FINAL_TIMEOUT_MS: number = 3000;

export class Recorder {
  /** 麦克风正在出声（finish 后为 false，但仍可能在等最终结果） */
  public static recording: boolean = false;
  /** 一段识别还没收尾（录着 / 等最终结果）：有语音输入待上屏 */
  public static active: boolean = false;
  /** 最近一次 partial 的整段文字（最终结果迟迟不来或发送时兜底用） */
  public static lastText: string = '';

  private static capturer: audio.AudioCapturer | undefined = undefined;
  private static pollTimer: number = -1;
  private static finishTimer: number = -1;
  private static onEvent: VoiceCallback | undefined = undefined;
  /** 每次会话 / 取消递增；异步回调回来对不上就丢弃 */
  private static token: number = 0;
  private static starting: boolean = false;
  /** start 还没回来就 finish 了：回来后再补收尾 */
  private static wantFinish: boolean = false;

  /** 有没有语音输入待上屏（录着或正在等最终结果） */
  public static pending(): boolean {
    return Recorder.active || Recorder.starting;
  }

  /**
   * 开始一段录音：建 AudioCapturer → start → 循环读 PCM 交引擎。
   * 事件经 onEvent(kind,text) 回：partial / final / error；final 与 error 后本段结束。
   * 返回 false 是没权限 / 设备不支持 / 被新会话顶掉。
   */
  public static async start(onEvent: VoiceCallback): Promise<boolean> {
    if (Recorder.pending()) {
      Recorder.cancel();
    }
    const token = ++Recorder.token;
    Recorder.onEvent = onEvent;
    Recorder.active = true;
    Recorder.starting = true;
    Recorder.recording = false;
    Recorder.wantFinish = false;
    Recorder.lastText = '';
    try {
      const streamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const capturerInfo: audio.AudioCapturerInfo = {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      };
      const options: audio.AudioCapturerOptions = { streamInfo: streamInfo, capturerInfo: capturerInfo };
      const capturer = await audio.createAudioCapturer(options);
      if (token !== Recorder.token) {
        Recorder.releaseCapturer(capturer);
        return false;
      }
      ImeEngine.voiceStart(16000);
      await capturer.start();
      if (token !== Recorder.token) {
        Recorder.releaseCapturer(capturer);
        return false;
      }
      Recorder.capturer = capturer;
      Recorder.starting = false;
      Recorder.recording = true;
      Recorder.startPoll(token);
      Recorder.readLoop(capturer, token);
      if (Recorder.wantFinish) {
        Recorder.wantFinish = false;
        Recorder.finish();
      }
      return true;
    } catch (err) {
      if (token === Recorder.token) {
        Recorder.starting = false;
        Recorder.active = false;
        Recorder.recording = false;
        Recorder.onEvent = undefined;
      }
      return false;
    }
  }

  /** 说完了：停麦、通知引擎收尾；继续轮询直到 final/error（超时用最后一次 partial 兜底） */
  public static finish(): void {
    if (!Recorder.active) {
      return;
    }
    if (Recorder.starting) {
      Recorder.wantFinish = true;
      return;
    }
    if (!Recorder.recording) {
      return;
    }
    Recorder.recording = false;
    Recorder.stopCapturer();
    ImeEngine.voiceFinish();
    if (Recorder.finishTimer === -1) {
      Recorder.finishTimer = setTimeout((): void => {
        Recorder.finishTimer = -1;
        if (Recorder.pending()) {
          Recorder.complete('final', Recorder.lastText);
        }
      }, FINAL_TIMEOUT_MS);
    }
  }

  /** 丢掉这一段（不等最终结果、不改输入框） */
  public static cancel(): void {
    const wasActive = Recorder.pending();
    ++Recorder.token;
    Recorder.clearTimers();
    Recorder.stopCapturer();
    Recorder.active = false;
    Recorder.recording = false;
    Recorder.starting = false;
    Recorder.wantFinish = false;
    Recorder.lastText = '';
    Recorder.onEvent = undefined;
    if (wasActive) {
      ImeEngine.voiceCancel();
    }
  }

  private static readLoop(capturer: audio.AudioCapturer, token: number): void {
    if (token !== Recorder.token || !Recorder.recording) {
      return;
    }
    capturer.read(4096, true).then((data: ArrayBuffer): void => {
      if (token !== Recorder.token || !Recorder.recording) {
        return;
      }
      if (data.byteLength > 0) {
        ImeEngine.voiceFeed(data);
      }
      setTimeout((): void => {
        Recorder.readLoop(capturer, token);
      }, 10);
    }).catch((): void => {
      if (token === Recorder.token && Recorder.recording) {
        setTimeout((): void => {
          Recorder.readLoop(capturer, token);
        }, 50);
      }
    });
  }

  private static startPoll(token: number): void {
    Recorder.stopPoll();
    Recorder.pollTimer = setInterval((): void => {
      if (token !== Recorder.token) {
        return;
      }
      const event = ImeEngine.pollVoice();
      if (event === null) {
        return;
      }
      const voice = event as Record<string, string>;
      const kind = voice['kind'] ?? '';
      const text = voice['text'] ?? '';
      if (kind === 'partial') {
        Recorder.lastText = text;
        Recorder.emit('partial', text);
      } else if (kind === 'final') {
        Recorder.complete('final', text.length > 0 ? text : Recorder.lastText);
      } else if (kind === 'error') {
        Recorder.complete('error', text);
      }
    }, POLL_MS);
  }

  /** 结束本段并把事件交给回调（先清状态再回调，回调里可立刻开始新一段） */
  private static complete(kind: string, text: string): void {
    const cb = Recorder.onEvent;
    ++Recorder.token;
    Recorder.clearTimers();
    Recorder.stopCapturer();
    Recorder.active = false;
    Recorder.recording = false;
    Recorder.starting = false;
    Recorder.wantFinish = false;
    Recorder.lastText = '';
    Recorder.onEvent = undefined;
    if (cb !== undefined) {
      cb(kind, text);
    }
  }

  private static emit(kind: string, text: string): void {
    const cb = Recorder.onEvent;
    if (cb !== undefined) {
      cb(kind, text);
    }
  }

  private static stopPoll(): void {
    if (Recorder.pollTimer !== -1) {
      clearInterval(Recorder.pollTimer);
      Recorder.pollTimer = -1;
    }
  }

  private static clearTimers(): void {
    Recorder.stopPoll();
    if (Recorder.finishTimer !== -1) {
      clearTimeout(Recorder.finishTimer);
      Recorder.finishTimer = -1;
    }
  }

  private static stopCapturer(): void {
    const capturer = Recorder.capturer;
    Recorder.capturer = undefined;
    if (capturer !== undefined) {
      Recorder.releaseCapturer(capturer);
    }
  }

  private static releaseCapturer(capturer: audio.AudioCapturer): void {
    capturer.stop().then((): void => {
      capturer.release().catch((): void => {
      });
    }).catch((): void => {
      capturer.release().catch((): void => {
      });
    });
  }
}
