/**
 * 注音大千键盘：四行注音键 + 底行。键面印注音符号，左上角标是大千键位的 ASCII 码，
 * 上屏发的就是那个码（引擎 zhuyin::layout::map_key 解码成注音，进组字）。
 * 键位对齐安卓 KeyboardLayout.zhuyin：首行 11 键平分自然略窄，末行十键缩 0.85 给删除让位；
 * 空格是一声（组字中还缺声调时引擎补）。
 * 排版、键宽与点击热区在 KeyboardBoard（键缝不留死区，宽屏自动左右分开）；这里只声明形态。
 */
import { KeyboardBoard } from './KeyboardBoard';

@Component
export struct ZhuyinKeyboard {
  build() {
    KeyboardBoard({ kind: 'zhuyin' })
  }
}
