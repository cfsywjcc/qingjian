/**
 * 壳 ↔ 内核（store / 云端出口）之间的 JSON 字面量类型：ArkTS 不允许没有类型声明的
 * 对象字面量（arkts-no-untyped-obj-literals），发请求、拼配置都先在这里声明接口。
 * 字段名与内核（qingjian-shell）的 serde 结构一致。
 */

/** InputOptions（字段名同 PC 配置，qingjian-shell options.rs） */
export interface InputOptionsJson {
  fuzzy: string[];
  full_width_punctuation: boolean;
  pair_punctuation: boolean;
  english_pair_punctuation: boolean;
  blocked: string[];
  english_in_chinese: boolean;
  chinese_first: boolean;
  learning_language: string;
  traditional_variant: string;
  learning: boolean;
  hold_selections: boolean;
  spelling_correction: boolean;
  follow_ups: boolean;
  domains: string[];
  disabled_dictionaries: string[];
  emoji: number;
  kaomoji: number;
  symbols: number;
  expression: string;
  question: string;
  question_mark: boolean;
}

/** 剪贴板请求（ClipboardRequest，op 区分） */
export interface ClipRequestJson {
  op: string;
  text?: string;
  index?: number;
  from?: string;
}

/** 常用语请求（PhraseRequest，op 区分） */
export interface PhraseRequestJson {
  op: string;
  text?: string;
  group?: string;
  code?: string;
  index?: number;
}

/** 生词本改动（VocabularyChange：known / remove） */
export interface VocabularyChangeJson {
  op: string;
  word: string;
  known?: boolean;
}

/** 生词本请求（字段名与 qingjian-shell store::vocabulary 的 VocabularyRequest 一致） */
export interface VocabularyRequestJson {
  language: string;
  search?: string;
  /** all / fresh / week / known（缺省 all） */
  filter?: string;
  level?: string;
  change?: VocabularyChangeJson;
}

/** 词库页请求（DictionaryRequest：列出 / 导入 / 删除） */
export interface DictRequestJson {
  op?: string;
  import?: string;
  remove?: string;
}

/** 语音识别配置（VoiceSettings）：鸿蒙版只用 local；api_key / resource_id 留空字段供内核结构兼容 */
export interface VoiceCfg {
  provider: string;
  api_key: string;
  resource_id: string;
  local_tier?: string;
  local_dir?: string;
  ort_lib?: string;
}

/** 同步清单（共享沙箱里的 manifest.json） */
export interface ManifestJson {
  last_message: string;
  time: number;
}

/** 共享目录中转：设置快照（字段名同 ImePrefs 的存储键；缺省字段表示不改/未知） */
export interface TransferSettingsJson {
  scheme?: string;
  shuangpin?: string;
  shuangpinRaw?: boolean;
  wubiMixed?: boolean;
  zhMode?: string;
  trad?: boolean;
  tradVariant?: string;
  fuzzy?: string[];
  domains?: string[];
  disabledDictionaries?: string[];
  fullWidthPunct?: boolean;
  englishInChinese?: boolean;
  englishEngine?: boolean;
  learning?: boolean;
  holdSelections?: boolean;
  spellingCorrection?: boolean;
  followUps?: boolean;
  learningLanguage?: string;
  theme?: string;
  kbScale?: number;
  kbFloat?: boolean;
  keyVibrate?: boolean;
  keyVibrateLevel?: number;
  keySound?: boolean;
  keyPopup?: boolean;
  keycapScale?: number;
  candidateScale?: number;
  fullFit?: boolean;
  leftHand?: boolean;
  statusBar?: boolean;
  keepChinese?: boolean;
  nineSide?: string;
  hwGrid?: boolean;
  physKeys?: boolean;
  clipboardLimit?: number;
  verboseLog?: boolean;
  voiceProvider?: string;
  voiceLocalTier?: string;
  voiceLocalReady?: boolean;
  voiceLocalDir?: string;
  tools?: string[];
  pageKeys?: string;
  extraPageKeys?: string[];
  highlightKeys?: string;
  expressionKey?: string;
  questionKey?: string;
  questionMark?: boolean;
  translationMod?: string;
  translationSecondMod?: string;
  commitCandidate?: string;
  commitRaw?: string;
  togglePunctShortcut?: boolean;
  toggleTradShortcut?: string;
}

/** 共享目录中转：主应用请求扩展执行的一条命令 */
export interface TransferCommandJson {
  id: number;
  /** export / backup / restore / clearLearning / clearClipboard / removeDict / vocabChange / refresh */
  op: string;
  target?: string;
  language?: string;
  search?: string;
  filter?: string;
  level?: string;
  text?: string;
  change?: string;
  /** vocabChange 标认识时传目标状态（true 标认识，false 取消） */
  known?: boolean;
  habits?: boolean;
  vocabulary?: boolean;
  /** restore 时要恢复的文件（共享目录 restore/ 下的路径）；installAsset 时 [src] 为共享目录 assets/ 下的下载文件 */
  paths?: string[];
  /** installAsset / removeAsset 的资源档位（仅 asr：160ms / 480ms） */
  tier?: string;
  /** installAsset 期望的原始文件 SHA-256，空串跳过校验 */
  sha256?: string;
}

/** 共享目录中转：某份按需资源的安装状态（key 为 kind 或 kind:tier） */
export interface TransferAssetJson {
  key: string;
  installed: boolean;
  bytes: number;
  message: string;
  at: number;
}

/** 备份包清单里的单个文件（path 为包内相对路径） */
export interface TransferManifestFileJson {
  path: string;
  size: number;
  sha256: string;
}

/** 备份包里的 manifest.json（完整性校验与恢复依据） */
export interface TransferManifestJson {
  format: string;
  version: number;
  scope: string;
  created: number;
  files: TransferManifestFileJson[];
  totalFiles: number;
  totalBytes: number;
}

/** 共享目录中转：最近一次备份结果（zip 在共享目录 backup/ 下） */
export interface TransferBackupJson {
  ready: boolean;
  scope: string;
  name: string;
  size: number;
  at: number;
  files: number;
  sha256: string;
  message: string;
}

/** 共享目录中转：最近一次恢复结果 */
export interface TransferRestoreJson {
  ok: boolean;
  scope: string;
  files: number;
  at: number;
  message: string;
  /** 正在恢复时为 false；完成（成功或失败）时为 true 或缺省 */
  done?: boolean;
}

/** 共享目录中转：主应用写给扩展的请求（设置补丁 + 命令队列） */
export interface TransferRequestJson {
  seq: number;
  at: number;
  settings?: TransferSettingsJson;
  commands?: TransferCommandJson[];
}

/** 共享目录中转：导出结果（文件已在共享目录 export/ 下） */
export interface TransferExportJson {
  ready: boolean;
  names: string[];
  at: number;
  message: string;
}

/** 导出文件清单条目（learning_files 出口的 {name, path}） */
export interface TransferFileJson {
  name: string;
  path: string;
}

/** 共享目录中转：扩展写给主应用的状态快照与命令结果 */
export interface TransferStateJson {
  seq: number;
  at: number;
  settings?: TransferSettingsJson;
  engineReady: boolean;
  message: string;
  lastCommand: string;
  lastResult: string;
  stats?: object;
  statsDetail?: object;
  vocab?: object;
  /** 最近一次生词本查询 / 改动后的分页结果（带 search/filter/level） */
  vocabPage?: object;
  /** vocabPage 对应的查询签名（language|search|filter|level），主应用据此判断结果是否过期 */
  vocabKey?: string;
  dicts?: object;
  files?: TransferFileJson[];
  clipboardCount?: number;
  export?: TransferExportJson;
  backup?: TransferBackupJson;
  restore?: TransferRestoreJson;
  assets?: TransferAssetJson[];
  assetPending?: string;
  assetMessage?: string;
}
