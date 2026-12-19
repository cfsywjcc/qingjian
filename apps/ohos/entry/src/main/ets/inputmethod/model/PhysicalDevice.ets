/**
 * 实体键盘检测（M7.1，docs/plan/ohos-core.md）：枚举输入设备看有没有字母键盘
 * （蓝牙 / USB / 2in1 自带），插拔走 inputDevice 的 change 监听。用法对齐参考工程
 * inputMethod-ohos 的 KeyboardController.KeyboardDevice。结果写 ImeState.PHYS_KB，
 * 状态变化时经 changeHook 通知 PanelController 显隐软键盘（反向 hook，避免互相 import）。
 *
 * 「接上了」要再过一道设置页的「监听物理键盘」开关（`ImePrefs.physKeys()`，2in1 缺省开、
 * 其它设备缺省关）：关掉时这里一律按没接键盘算，面板留在软键盘形态、按键全部冒泡给应用。
 */
import { inputDevice } from '@kit.InputKit';
import { ImeState } from './ImeState';
import { ImePrefs } from './ImePrefs';

export class PhysicalDevice {
  /** 连接状态变化时由 PanelController 注册的回调（参数是接上了没有） */
  public static changeHook: ((connected: boolean) => void) | undefined = undefined;
  private static connected: boolean = false;
  private static inited: boolean = false;

  /** onCreate 调一次：先查一遍再挂插拔监听——开机前已连接的键盘这里就能查到 */
  public static init(): void {
    void PhysicalDevice.refresh();
    try {
      inputDevice.on('change', (): void => {
        // 设备增删只是「重新检测」的触发条件，连接与否以 refresh 的枚举结果为准
        void PhysicalDevice.refresh();
      });
    } catch (error) {
      // 监听挂不上就只靠首次枚举（不致命，插拔感知失效而已）
    }
  }

  public static onDestroy(): void {
    try {
      inputDevice.off('change');
    } catch (error) {
    }
  }

  /** 枚举一遍设备：有字母键盘（ALPHABETIC_KEYBOARD）就算接上了；状态变化时通知 hook */
  public static async refresh(): Promise<boolean> {
    let connected = false;
    try {
      const ids = await inputDevice.getDeviceIds();
      for (const id of ids) {
        try {
          if (inputDevice.getKeyboardTypeSync(id) === inputDevice.KeyboardType.ALPHABETIC_KEYBOARD) {
            connected = true;
            break;
          }
        } catch (error) {
          // 单个设备查不到类型就跳过，看下一个
        }
      }
    } catch (error) {
      // 设备列表拿不到：保持上一次的状态
      return PhysicalDevice.connected;
    }
    const first = !PhysicalDevice.inited;
    // 关掉「监听物理键盘」后等同于没接键盘：软键盘照常弹，物理按键归应用
    const effective = connected && ImePrefs.physKeys();
    const changed = first || effective !== PhysicalDevice.connected;
    PhysicalDevice.inited = true;
    PhysicalDevice.connected = effective;
    // 检测触发极少（启动与插拔），直接写，不走 ImeState 的私有守卫
    AppStorage.setOrCreate(ImeState.PHYS_KB, effective);
    if (changed && PhysicalDevice.changeHook) {
      PhysicalDevice.changeHook(effective);
    }
    return effective;
  }

  /** 是否按「接了实体键盘」处理（已过「监听物理键盘」开关） */
  public static isConnected(): boolean {
    return PhysicalDevice.connected;
  }
}
