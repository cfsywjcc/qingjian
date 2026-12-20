import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { ImeShare } from '../inputmethod/model/ImeShare';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import { ImeSession } from '../inputmethod/model/ImeSession';
import { ImeState } from '../inputmethod/model/ImeState';
import { Palette } from '../inputmethod/model/Palette';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
    // 设置应用与键盘面板共用一份 AppStorage 状态；设置落盘（有 dataGroupIds 时走共享沙箱）
    if (AppStorage.get<string>(ImeState.MODE) === undefined) {
      ImeSession.init();
    }
    ImePrefs.init(this.context);
    // 主应用里也要按系统深浅色刷主题配色（外观页主题缩略图、面板预览页共用）
    Palette.bind(this.context.resourceManager);
    // 主应用写设置后把快照写进共享目录中转（共享目录只做文件中转，扩展负责应用）
    ImePrefs.onPersist = (): void => {
      ImeTransfer.publishSettings();
    };
    void ImeShare.init(this.context).then((): void => {
      const group = ImeShare.groupDir();
      const userDir = group !== '' ? `${group}/user` : `${this.context.filesDir}/user`;
      ImeEngine.setDirs(userDir, userDir);
      // 扩展写来的状态快照里有最新设置：进页面前先同步到本端
      ImeTransfer.hydrateSettings();
    });
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
    });

    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    // Ability has brought to foreground
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    // Ability has back to background
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }

  /** 系统深浅色切换：主应用里的主题缩略图 / 预览配色跟着刷 */
  onConfigurationUpdate(newConfig: Configuration): void {
    Palette.onConfigChange(newConfig.colorMode);
  }
}