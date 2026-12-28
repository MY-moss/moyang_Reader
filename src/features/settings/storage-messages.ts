const zh = {
  "storage.title": "存储位置",
  "storage.intro": "把资料放在容量充足的磁盘。这里显示实际保存位置，日常笔记仍留在你自己的文件夹里。",
  "storage.loading": "正在统计本机存储…",
  "storage.browser": "浏览器预览的数据由浏览器管理。请在 Windows 桌面版选择磁盘和迁移数据。",
  "storage.rollback": "迁移未完整回退。请关闭相关 Agent 连接，核对原位置和下列保留副本后再恢复；不要删除这些数据。",
  "storage.keep": "需要保留的原副本：",
  "storage.left": "以下旧副本尚未清理，可在确认新位置可用后处理：",
  "storage.alias": "已有连接通过原路径访问；内容实际保存在上方位置。",
  "storage.refresh": "刷新占用",
  "storage.choose": "选择新位置",
  "storage.scope": "迁移范围",
  "storage.all": "全部应用数据（不含程序更新目录）",
  "storage.scopeNote":
    "可逐项迁移到不同磁盘。父目录迁移保留已分开的目录链接；系统临时目录由 Windows 管理，导出文件每次可自行选择位置。",
  "storage.target": "迁移到",
  "storage.models": "同时迁移独立保存的模型",
  "storage.modelsNote": "父目录内的模型随父目录迁移；勾选后也迁移另行存放的模型。迁移前请停止模型服务。",
  "storage.prepareNote":
    "检查后会列出迁移范围。开始时先保存内容，关闭应用，复制并校验文件，再自动重新打开。请先关闭正在连接该资料库的 Agent。",
  "storage.checking": "正在检查…",
  "storage.check": "检查迁移",
  "storage.needed": "需要迁移",
  "storage.free": "目标剩余",
  "storage.planNote":
    "复制验证成功后释放原数据占用，原路径保留为很小的目录链接，已有 MCP 配置仍可使用。迁移失败会恢复原路径，并保留失败信息。",
  "storage.start": "保存并迁移",
  "storage.notes": "其他占用和使用提醒",
  "storage.program": "应用与在线更新包：{path}。更新包不包含模型，上一版保留以便回退。",
  "storage.snapshots":
    "自动 AI 快照与历史随资料库一起迁移；你手动导出的备份仍在原来选择的位置。界面数据包含未完成草稿，不能当作缓存直接删除。",
  "storage.drive": "请使用稳定连接的本机磁盘。断开移动硬盘后不要删除原路径链接或新建空资料库；重新接好磁盘再启动。",
  "storage.ollama": "外部 Ollama 使用 OLLAMA_MODELS：{path}。请在该服务中更改位置。",
  "storage.external": "独立安装的 Ollama、第三方 MCP 和其他 Agent 的数据由各自管理，本功能只迁移上方列出的本应用数据。",
  "storage.starting": "正在保存并准备迁移",
  "storage.reopening": "窗口关闭后请稍等，完成后会自动重新打开。",
  "storage.location.data": "知识、记忆、技能、聊天、扩展与阅读设置",
  "storage.location.config": "应用配置",
  "storage.location.cache": "界面数据、草稿与缓存",
  "storage.location.ai": "独立 AI 数据位置",
  "storage.location.webview": "界面与浏览器缓存",
  "storage.location.models": "本应用的本地模型",
  "storage.location.snapshots": "AI 自动快照",
  "storage.location.chat": "API 服务与聊天记录",
  "storage.location.extensions": "扩展安装与配置",
  "storage.location.downloads": "应用更新与保留版本",
};
export type StorageKey = keyof typeof zh;
const en: Record<StorageKey, string> = {
  "storage.title": "Storage locations",
  "storage.intro":
    "Choose a drive with enough space. These are the actual data locations. Your notes stay in your own folders.",
  "storage.loading": "Measuring local storage…",
  "storage.browser": "Your browser manages preview data. To choose a drive or move data, open the Windows desktop app.",
  "storage.rollback":
    "The move did not roll back completely. Disconnect any agents using this library and check the original locations and retained copies before recovering. Do not delete these files.",
  "storage.keep": "Original copies to keep: ",
  "storage.left": "Old copies remain. Check that the new location works before removing them: ",
  "storage.alias": "Existing connections still use the original path. Files are stored at the location above.",
  "storage.refresh": "Refresh usage",
  "storage.choose": "Choose a new location",
  "storage.scope": "What to move",
  "storage.all": "All app data (except the program update folder)",
  "storage.scopeNote":
    "You can move each category to a different drive. Moving a parent folder preserves links to separately stored folders. Windows manages temporary files; you choose where each export is saved.",
  "storage.target": "Move to",
  "storage.models": "Include separately stored models",
  "storage.modelsNote":
    "Models in a parent folder move with it. Select this to move separately stored models too. Stop the model service first.",
  "storage.prepareNote":
    "Check the move to see what it includes. When you start, the app saves your work, closes, copies and verifies the files, then reopens. Disconnect any agents using this library first.",
  "storage.checking": "Checking…",
  "storage.check": "Check move",
  "storage.needed": "Data to move:",
  "storage.free": "Free at destination:",
  "storage.planNote":
    "Once the copy is verified, the original path becomes a small directory link so existing MCP configurations still work. If the move fails, the app attempts to restore the original path and keeps a failure report.",
  "storage.start": "Save and move",
  "storage.notes": "Other storage and usage notes",
  "storage.program":
    "App and update packages: {path}. Updates exclude models. The previous version is kept for rollback.",
  "storage.snapshots":
    "Automatic AI snapshots and history move with the library. Manually exported backups stay where you saved them. Interface data includes unfinished drafts; do not delete it as cache.",
  "storage.drive":
    "Use a reliably connected local drive. If you unplug an external drive, do not remove the old path link or create an empty library. Reconnect it before starting the app.",
  "storage.ollama": "External Ollama uses OLLAMA_MODELS: {path}. Change this location in Ollama.",
  "storage.external":
    "Separate Ollama installations, third-party MCP services and other agents manage their own data. Only the app locations listed above are moved.",
  "storage.starting": "Saving and preparing to move",
  "storage.reopening": "After the window closes, wait for the app to reopen automatically.",
  "storage.location.data": "Knowledge, memory, skills, chats, extensions and reading settings",
  "storage.location.config": "App configuration",
  "storage.location.cache": "Interface data, drafts and cache",
  "storage.location.ai": "Separate AI data",
  "storage.location.webview": "Web interface and browser cache",
  "storage.location.models": "Local app models",
  "storage.location.snapshots": "Automatic AI snapshots",
  "storage.location.chat": "API services and chat history",
  "storage.location.extensions": "Installed extensions and configuration",
  "storage.location.downloads": "App updates and retained versions",
};

export const storageMessages = { "zh-CN": zh, "en-US": en };

export function storageLocationKey(id: string): StorageKey | undefined {
  const key = `storage.location.${id}`;
  return Object.hasOwn(zh, key) ? (key as StorageKey) : undefined;
}
