/**
 * A6 词库页（harmony-ui.md）：领域词库开关（条数从内核读）→ 导入的词库（列表 + 导入 + 删除）。
 * 导入只在主应用里可用（输入法扩展受安全模式管控，拿不到文件选择器）；
 * 扩展侧经共享沙箱接收（ImeShare），下次唤起生效。
 * 词库列表与导入 / 删除都走内核 `dictionaries` 出口（TSV / Rime / 只有词的表都转 .qj）。
 */
import { fileIo, picker } from '@kit.CoreFileKit';
import { Context } from '@kit.AbilityKit';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeSession } from '../inputmethod/model/ImeSession';
import { ImeState } from '../inputmethod/model/ImeState';
import { ImeShare } from '../inputmethod/model/ImeShare';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import { DictRequestJson, TransferCommandJson } from '../inputmethod/model/SettingsJson';
import { SetFoot, SetGroup, SetGroupTitle, SetSwitchRow } from './SettingsUI';

/** 通用扩展词库缺省开着，关掉记进 disabled_dictionaries；其余领域词库缺省关着，打开记进 domains（同内核 GENERAL_DICTIONARY） */
const GENERAL_DICT_ID = 'general';

interface DictEntry {
  id: string;
  name: string;
  license: string;
  entries: number;
}

interface DictPage {
  domains: DictEntry[];
  imported: DictEntry[];
  message: string;
}

@Component
export struct DictSettingsPage {
  /** 是否在主应用里（扩展里隐藏导入：受安全模式管控） */
  allowImport: boolean = true;
  @State page: DictPage | null = null;
  @State enabledDomains: string[] = [];
  @State disabledDicts: string[] = [];
  @State toast: string = '';
  private context: Context | undefined = undefined;
  @StorageProp(ImeState.REVISION) @Watch('onRevision') revision: number = 0;

  private onRevision(): void {
    this.enabledDomains = ImePrefs.domains();
    this.disabledDicts = ImePrefs.disabledDictionaries();
    this.reload();
  }

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as Context;
    if (!ImeEngine.extension) {
      ImeTransfer.hydrateSettings();
    }
    this.enabledDomains = ImePrefs.domains();
    this.disabledDicts = ImePrefs.disabledDictionaries();
    this.reload();
  }

  /** 词库列表：扩展进程直接读；主应用读扩展写出的状态快照 */
  private reload(): void {
    if (ImeEngine.extension) {
      const request: DictRequestJson = { op: 'list' };
      const raw = ImeEngine.dictionariesAt(ImeEngine.dataDir, ImeEngine.userDir, request);
      this.page = raw === null ? null : raw as DictPage;
      return;
    }
    const state = ImeTransfer.readState();
    if (state !== null && state.dicts !== undefined) {
      this.page = state.dicts as DictPage;
    }
  }

  /** 某个领域词库当前是否开着（通用扩展词库看 disabled，其余看 domains） */
  private domainOn(id: string): boolean {
    if (id === GENERAL_DICT_ID) {
      return this.disabledDicts.indexOf(id) < 0;
    }
    return this.enabledDomains.indexOf(id) >= 0;
  }

  /** 开 / 关一个领域词库（随 InputOptions 交进引擎） */
  private toggleDomain(id: string, on: boolean): void {
    if (id === GENERAL_DICT_ID) {
      const disabled = this.disabledDicts.slice();
      const idx = disabled.indexOf(id);
      if (on && idx >= 0) {
        disabled.splice(idx, 1);
      }
      if (!on && idx < 0) {
        disabled.push(id);
      }
      this.disabledDicts = disabled;
      ImePrefs.setDisabledDictionaries(disabled);
      ImeSession.applyOptions();
      return;
    }
    const list = this.enabledDomains.slice();
    const idx = list.indexOf(id);
    if (on && idx < 0) {
      list.push(id);
    }
    if (!on && idx >= 0) {
      list.splice(idx, 1);
    }
    this.enabledDomains = list;
    ImePrefs.setDomains(list);
    ImeSession.applyOptions();
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 页面没挂好时忽略
    }
  }

  /** 导入：文件选择器选 TSV / Rime / .qj → 拷进共享沙箱 incoming/，扩展下次启动导入 */
  private async importDict(): Promise<void> {
    if (this.context === undefined) {
      return;
    }
    if (!ImeShare.isUsable()) {
      this.toast = '共享沙箱不可用，暂时无法导入词库';
      this.showToast(this.toast);
      return;
    }
    const incoming = ImeShare.incomingDir(this.context);
    if (incoming === '') {
      this.toast = '共享沙箱不可用，暂时无法导入词库';
      this.showToast(this.toast);
      return;
    }
    try {
      const view = new picker.DocumentViewPicker(this.context);
      const uris = await view.select({
        maxSelectNumber: 1,
        fileSuffixFilters: ['.tsv', '.yaml', '.qj', '.txt']
      });
      if (uris.length === 0) {
        return;
      }
      const src = uris[0];
      const name = decodeURIComponent(src.substring(src.lastIndexOf('/') + 1));
      const file = await fileIo.open(src, fileIo.OpenMode.READ_ONLY);
      const stat = await fileIo.stat(file.fd);
      if (stat.size > 50 * 1024 * 1024) {
        this.toast = '文件太大（上限 50 MB）';
        await fileIo.close(file);
        return;
      }
      const buf = new ArrayBuffer(stat.size);
      await fileIo.read(file.fd, buf);
      await fileIo.close(file);
      try {
        await fileIo.mkdir(incoming);
      } catch (mkErr) {
        // 已存在就算了
      }
      const dst = `${incoming}/${name}`;
      const out = await fileIo.open(dst,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      await fileIo.write(out.fd, buf);
      await fileIo.close(out);
      this.toast = '已收录，下次唤起输入法时导入';
    } catch (err) {
      this.toast = `导入失败：${String(err)}`;
    }
  }

  /** 删除一个导入词库：扩展进程直接删；主应用写删除命令交给扩展 */
  private removeDict(id: string): void {
    if (ImeEngine.extension) {
      const request: DictRequestJson = { remove: id };
      const raw = ImeEngine.dictionariesAt(ImeEngine.dataDir, ImeEngine.userDir, request);
      if (raw !== null) {
        this.page = raw as DictPage;
        this.toast = (raw as DictPage).message;
      } else {
        this.toast = '删除词库失败';
      }
      return;
    }
    const cmd: TransferCommandJson = { id: Date.now(), op: 'removeDict', target: id };
    const ok = ImeTransfer.sendCommand(cmd);
    this.toast = ok ? '已请求删除，唤起输入法后生效' : '共享目录不可用，无法删除';
  }

  build() {
    Scroll() {
      Column() {
        SetGroupTitle({ label: '领域词库' })
        SetGroup() {
          ForEach(this.page !== null ? this.page.domains : [], (entry: DictEntry, index: number) => {
            SetSwitchRow({
              title: entry.name,
              desc: `${entry.entries} 条`,
              on: this.domainOn(entry.id),
              index: index,
              total: this.page !== null ? this.page.domains.length : 1,
              onChange: (on: boolean): void => {
                this.toggleDomain(entry.id, on);
              }
            })
          }, (entry: DictEntry) => `d_${entry.id}`)
          if (this.page === null || this.page.domains.length === 0) {
            Text('词库清单要等输入法装配好后才能读到')
              .fontSize(13)
              .fontColor($r('app.color.set_sub'))
              .width('100%')
              .padding(14)
          }
        }
        SetFoot({ label: '关掉的领域词库不出候选，随时再开。' })

        SetGroupTitle({ label: '导入的词库' })
        SetGroup() {
          if (this.page !== null && this.page.imported.length > 0) {
            ForEach(this.page.imported, (entry: DictEntry, index: number) => {
              Column() {
                Row() {
                  Column() {
                    Text(entry.name)
                      .fontSize(16)
                      .fontColor($r('app.color.set_text'))
                    Text(`${entry.entries} 条${entry.license.length > 0 ? ` · ${entry.license}` : ''}`)
                      .fontSize(12)
                      .fontColor($r('app.color.set_sub'))
                      .margin({ top: 3 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Text('删除')
                    .fontSize(14)
                    .fontColor($r('app.color.set_danger'))
                    .padding(8)
                    .onClick((): void => {
                      this.removeDict(entry.id);
                    })
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 12, bottom: 12 })

                if (index < (this.page as DictPage).imported.length - 1) {
                  Divider().color($r('app.color.set_line')).strokeWidth(0.5)
                    .margin({ left: 14, right: 14 })
                }
              }
              .width('100%')
            }, (entry: DictEntry) => `i_${entry.id}`)
          } else {
            Text('还没有导入词库')
              .fontSize(14)
              .fontColor($r('app.color.set_sub'))
              .width('100%')
              .padding(14)
          }
          if (this.allowImport) {
            Text('导入词库（TSV / Rime / .qj）')
              .fontSize(16)
              .fontColor($r('app.color.set_brand'))
              .width('100%')
              .height(48)
              .padding({ left: 14, right: 14 })
              .onClick((): void => {
                this.importDict();
              })
          }
        }
        if (!this.allowImport) {
          SetFoot({ label: '导入要在主应用里做：输入法扩展受安全模式管控，打不开文件选择器。' })
        }
        if (this.page !== null && this.page.message.length > 0) {
          SetFoot({ label: this.page.message })
        }
        if (this.toast.length > 0) {
          SetFoot({ label: this.toast })
        }

        Column().height(24)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }
}
