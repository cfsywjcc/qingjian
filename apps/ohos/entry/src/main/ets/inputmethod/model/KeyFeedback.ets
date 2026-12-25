/**
 * 按键声音与振动（参考简单输入法 inputMethod-ohos 的 SoundPool 方案）：
 * 两个短音效随包放 rawfile，进来时建一个 SoundPool 复用；按下键时播一下、按设定震一下。
 * 基础体验模式下系统禁用扬声器与振动，调用会失败，这里静默降级（只读一次，不反复报错）。
 */
import { Context } from '@kit.AbilityKit';
import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';
import { ImeState } from './ImeState';
import { ImePrefs } from './ImePrefs';
import { PanelController } from './PanelController';

/** 按键音走媒体音量流（对齐简单输入法 SoundPool）：音量随系统的媒体音量变，而不是通知音量 */
const RENDERER_INFO: audio.AudioRendererInfo = {
  usage: audio.StreamUsage.STREAM_USAGE_AUDIOBOOK,
  rendererFlags: 1
};

export class KeyFeedback {
  private static pool: Promise<media.SoundPool> | null = null;
  /** 0 = 敲键，1 = 删除；按 load 完成顺序下标 */
  private static soundIds: number[] = [];
  private static playing: number = 0;
  private static soundOff: boolean = false;
  private static vibOff: boolean = false;
  private static context: Context | null = null;
  /** 系统媒体音量（0~1）；播放时乘到音量上，音效跟着媒体音量大小走 */
  private static mediaVol: number = 1;
  /** 与其他应用同时出声：音频会话只激活一次 */
  private static sessionActivated: boolean = false;

  /** 输入法扩展 onCreate 调一次；没有权限 / 不支持时直接降级 */
  public static init(context: Context): void {
    KeyFeedback.context = context;
    if (!canIUse('SystemCapability.Multimedia.Media.SoundPool')) {
      KeyFeedback.soundOff = true;
      return;
    }
    try {
      const pool = media.createSoundPool(2, RENDERER_INFO);
      KeyFeedback.pool = pool;
      void pool.then((sp: media.SoundPool): void => {
        sp.on('playFinished', (): void => {
          KeyFeedback.playing = Math.max(0, KeyFeedback.playing - 1);
        });
      }).catch((): void => {
        KeyFeedback.soundOff = true;
      });
      // 顺序 load：下标 0 是敲键音，1 是删除音
      void KeyFeedback.load('key_tap.wav')
        .then((): Promise<void> => KeyFeedback.load('key_delete.wav'))
        .catch((): void => {
          // 音效加载失败只影响声音，振动照常
        });
      KeyFeedback.watchMediaVolume();
    } catch (error) {
      KeyFeedback.soundOff = true;
    }
  }

  /** 跟踪系统媒体音量：读一次初值并监听变化（对齐简单输入法的 getVolume / streamVolumeChange） */
  private static watchMediaVolume(): void {
    try {
      const volumeManager = audio.getAudioManager().getVolumeManager();
      if (deviceInfo.sdkApiVersion >= 20) {
        // 播放器走 AUDIOBOOK 流，音量也读同一条流（相对音量 0~1，同步返回）
        KeyFeedback.mediaVol = KeyFeedback.clampVolume(
          volumeManager.getVolumeByStream(audio.StreamUsage.STREAM_USAGE_AUDIOBOOK));
        volumeManager.on('streamVolumeChange', audio.StreamUsage.STREAM_USAGE_AUDIOBOOK,
          (event: audio.StreamVolumeEvent): void => {
            KeyFeedback.mediaVol = KeyFeedback.clampVolume(event.volume);
          });
      } else {
        // API 20 以前只有音量组接口：媒体流 volumeType 2，绝对音量 0~15 归一化
        void volumeManager.getVolumeGroupManager(audio.DEFAULT_VOLUME_GROUP_ID)
          .then((groupManager: audio.AudioVolumeGroupManager): Promise<number> => {
            return groupManager.getVolume(2);
          }).then((volume: number): void => {
            KeyFeedback.mediaVol = KeyFeedback.clampVolume(volume / 15);
          }).catch((): void => {
          });
        volumeManager.on('volumeChange', (event: audio.VolumeEvent): void => {
          if (event.volumeType === 2) {
            KeyFeedback.mediaVol = KeyFeedback.clampVolume(event.volume / 15);
          }
        });
      }
    } catch (error) {
      // 读不到音量就按最大音量播，不影响按键本身
    }
    // 与其他应用同时出声：媒体流要激活音频会话并声明混音，不然可能打断正在放的音乐
    try {
      if (!KeyFeedback.sessionActivated) {
        KeyFeedback.sessionActivated = true;
        const sessionManager = audio.getAudioManager().getSessionManager();
        const strategy: audio.AudioSessionStrategy = {
          concurrencyMode: audio.AudioConcurrencyMode.CONCURRENCY_MIX_WITH_OTHERS
        };
        sessionManager.activateAudioSession(strategy).catch((err: BusinessError): void => {
          KeyFeedback.sessionActivated = false;
        });
      }
    } catch (error) {
      KeyFeedback.sessionActivated = false;
    }
  }

  private static clampVolume(volume: number): number {
    if (volume <= 0) {
      return 0;
    }
    return volume > 1 ? 1 : volume;
  }

  private static async load(file: string): Promise<void> {
    const ctx = KeyFeedback.context;
    const pool = KeyFeedback.pool;
    if (ctx === null || pool === null) {
      return;
    }
    const raw = await ctx.resourceManager.getRawFd(file);
    const sp = await pool;
    const id = await sp.load(raw.fd, raw.offset, raw.length);
    KeyFeedback.soundIds.push(id);
  }

  /** KeyCap 按下时调用；开关与安全模式在这里统一判断 */
  public static tap(isDelete: boolean): void {
    const sound = AppStorage.get<boolean>(ImeState.KEY_CLICK_SOUND) ?? true;
    const vibrate = AppStorage.get<boolean>(ImeState.KEY_SOUND) ?? true;
    if ((!sound && !vibrate) || !PanelController.fullAccess()) {
      return;
    }
    if (vibrate) {
      KeyFeedback.vibrate();
    }
    if (sound) {
      KeyFeedback.playSound(isDelete);
    }
  }

  /** 长按到点（空格进语音）：只震不响，同安卓 Haptics.hold */
  public static hold(): void {
    const vibrate = AppStorage.get<boolean>(ImeState.KEY_SOUND) ?? true;
    if (!vibrate || !PanelController.fullAccess()) {
      return;
    }
    KeyFeedback.vibrate();
  }

  /** 震动档位：关 / 轻 / 中，对应 KeyboardSettings 的三段 */
  private static vibrate(): void {
    if (KeyFeedback.vibOff) {
      return;
    }
    const level = ImePrefs.getNumberPub('keyVibrateLevel', 2);
    if (level <= 0) {
      return;
    }
    const duration = level === 1 ? 12 : (level >= 3 ? 40 : 26);
    try {
      void vibrator.startVibration({ type: 'time', duration: duration },
        { id: 0, usage: 'touch' }).catch((): void => {
          KeyFeedback.vibOff = true;
        });
    } catch (error) {
      KeyFeedback.vibOff = true;
    }
  }

  private static playSound(isDelete: boolean): void {
    if (KeyFeedback.soundOff || KeyFeedback.playing >= 2) {
      return;
    }
    const pool = KeyFeedback.pool;
    const id = KeyFeedback.soundIds[isDelete ? 1 : 0];
    if (pool === null || id === undefined) {
      return;
    }
    KeyFeedback.playing++;
    const volume = 0.55 * KeyFeedback.mediaVol;
    void pool.then((sp: media.SoundPool): Promise<number> => {
      return sp.play(id, { leftVolume: volume, rightVolume: volume });
    }).catch((): void => {
      KeyFeedback.playing = Math.max(0, KeyFeedback.playing - 1);
      KeyFeedback.soundOff = true;
    });
    // playFinished 偶尔丢失，兜底复位计数，否则连打几下之后再也不响
    setTimeout((): void => {
      KeyFeedback.playing = Math.max(0, KeyFeedback.playing - 1);
    }, 400);
  }
}
