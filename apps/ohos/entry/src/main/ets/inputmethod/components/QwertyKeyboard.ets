/**
 * 26 键键盘（原型 K1）：四行键。
 * 排版、键宽与点击热区都在 KeyboardBoard（键缝、行间与两端缩进都算在格子里，不留死区；
 * 面板够宽（平板）时自动左右分开，中间留白）；这里只声明形态。
 */
import { KeyboardBoard } from './KeyboardBoard';

@Component
export struct QwertyKeyboard {
  build() {
    KeyboardBoard({ kind: 'qwerty' })
  }
}
