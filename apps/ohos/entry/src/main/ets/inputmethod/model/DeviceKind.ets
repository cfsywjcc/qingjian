/**
 * 设备厂商判断：识别设备厂商是否为华为。
 * 华为设备（商业版鸿蒙）有系统底栏，开源鸿蒙适配缺省关；其它设备缺省开。
 * 只在启动早期判一次，缓存复用。
 */
import { deviceInfo } from '@kit.BasicServicesKit';

export class DeviceKind {
  private static cached: boolean | null = null;

  /** 设备厂商是不是华为；取不到设备信息时按非华为处理（开源鸿蒙适配缺省开） */
  public static isHuawei(): boolean {
    if (DeviceKind.cached === null) {
      try {
        const manufacture = (deviceInfo.manufacture ?? '').toUpperCase();
        DeviceKind.cached = manufacture.includes('HUAWEI') || manufacture.includes('华为');
      } catch (err) {
        DeviceKind.cached = false;
      }
    }
    return DeviceKind.cached;
  }
}
