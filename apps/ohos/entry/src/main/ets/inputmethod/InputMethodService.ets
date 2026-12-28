/**
 * 输入法扩展入口：HarmonyOS 输入法框架拉起的应用生命周期。
 * 引擎装配在 onCreate 一次做完：随包数据全部在安装包 resfile（系统安装时已自动解出、只读），
 * 经 context.resourceDir 直接交给内核，无需解包；学习数据落共享沙箱 / filesDir/user。
 * 输入会话的起止由 PanelController 的 inputStart / inputStop 回调接（syncEngine / resetHook）。
 * 框架事件（inputStart/inputStop 等）在 PanelController 里注册。
 */
import { Configuration, ConfigurationConstant, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { InputMethodExtensionAbility } from '@kit.IMEKit';
import { PanelController } from './model/PanelController';
import { ImeSession } from './model/ImeSession';
import { ImeDataSync } from './model/ImeDataSync';
import { ImeEngine } from './model/ImeEngine';
import { ImePrefs } from './model/ImePrefs';
import { ImeShare } from './model/ImeShare';
import { ImeState } from './model/ImeState';
import { LocalVoiceStateFile } from './model/LocalVoiceState';
import { Native } from './model/Native';
import { Palette } from './model/Palette';
import { KeyFeedback } from './model/KeyFeedback';
import { ClipboardWatcher } from './model/ClipboardWatcher';

const DOMAIN = 0x0000;
const TAG = 'QingjianIme';

export default class QingjianImeService extends InputMethodExtensionAbility {
  onCreate(want: Want): void {
    // 初始化状态与面板，注册输入会话监听
    ImeSession.init();
    // 设置落盘（dataGroupIds 批下来时与主应用走共享沙箱）
    ImePrefs.init(this.context);
    // 输入桩由 ImeSession.init 挂上；收到系统的空子类型（undefined）时 ImeSubtype 会立刻补报具体项
    // 剪贴板变化通知（只订阅 update，不读系统剪贴板内容）
    ClipboardWatcher.start();
    // 隐私政策：共享 prefs 可用时以主应用的同意状态为准；不可用时无法判定，不拦截以免键盘不可用
    AppStorage.setOrCreate(ImeState.PRIVACY_OK, !ImePrefs.shared || ImePrefs.privacyAgreed());
    // 按键音与振动：音效池只读包内 rawfile，基础体验模式下调用会失败并静默降级
    KeyFeedback.init(this.context);
    PanelController.onCreate(this.context);
    // 引擎装配：随包数据在 resfile（安装时系统自动解出、只读），词库 .qj 直接 mmap，无需解包；
    // 共享沙箱批下来时学习数据放共享目录（主应用设置页读同一份统计与生词本），
    // 没批下来退回扩展自己的 filesDir/user。getGroupDir 是异步的，先探测再装配。
    // 装不上（handle 0）就字母原样上屏，与安卓「没装好之前字母原样上屏」一致
    try {
      const dataDir = `${this.context.resourceDir}/data`;
      void ImeShare.init(this.context).then((): void => {
        try {
          const group = ImeShare.groupDir();
          const userDir = group !== '' ? `${group}/user` : `${this.context.filesDir}/user`;
          ImeEngine.start(dataDir, userDir);
          // 语音模型随包（480ms 档，resfile 只读直用）：升级后旧配置的模型目录可能还指着
          // 已不存在的 filesDir/data，encoder 不在了就重指到 resfile 并置就绪
          const modelDir = `${dataDir}/models/asr/480ms`;
          let dirValid = false;
          try {
            dirValid = ImePrefs.voiceLocalDir().length > 0 && fs.accessSync(`${ImePrefs.voiceLocalDir()}/encoder.int8.onnx`);
          } catch (err) {
            dirValid = false;
          }
          if (!dirValid) {
            ImePrefs.setVoiceLocalTier('480ms');
            ImePrefs.setVoiceLocalDir(modelDir);
            ImePrefs.setVoiceLocalReady(true);
            // 共享沙箱不可用时状态文件落 filesDir/data（resfile 只读，不能当 fallback）
            LocalVoiceStateFile.write(ImeShare.stateDir(`${this.context.filesDir}/data`), {
              enabled: ImePrefs.voiceProvider() === 'local', tier: '480ms', dir: modelDir
            });
          }
          // 主应用放进共享沙箱的词库在这里接进来
          ImeDataSync.sync(this.context);
          hilog.info(DOMAIN, TAG,
            'engine: dataDir=%{public}s userDir=%{public}s handle=%{public}d version=%{public}s',
            dataDir, userDir, ImeEngine.handle, Native.version());
        } catch (err) {
          hilog.error(DOMAIN, TAG, 'engine failed: %{public}s', String(err));
        }
        ImeSession.syncEngine();
      });
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'engine bootstrap failed: %{public}s', String(err));
    }
  }

  /** 系统配置变了：深浅色换配色；横竖屏/字体等变化顺带重读屏幕尺寸、重排面板。
   *  display 的 change 事件在输入法扩展里偶有漏发，这里作为第二重保障。 */
  onConfigurationUpdate(newConfig: Configuration): void {
    Palette.onConfigChange(newConfig.colorMode);
    PanelController.onDisplayChange();
  }

  onDestroy(): void {
    // 学习数据落盘：销毁会话带 flush_learning
    ClipboardWatcher.stop();
    ImeEngine.stop();
    PanelController.onDestroy();
  }
}
