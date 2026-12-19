/**
 * 26 键符号键盘（「符」键直达，键位对齐安卓 symbols()）：
 * 第一行数字、第二行常用标点、第三行长标点 + 删除、第四行 更多/返回/空格/中英/⏎。
 * 「更多」才进完整符号面板（SymbolPanel）。
 * 排版、键宽与点击热区在 KeyboardBoard（键缝不留死区，宽屏自动左右分开）；这里只声明形态。
 */
import { KeyboardBoard } from './KeyboardBoard';

@Component
export struct SymbolPadKeyboard {
  build() {
    KeyboardBoard({ kind: 'symbolPad' })
  }
}
