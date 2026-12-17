// Auto-generated from harmony/CHANGELOG.md by harmony/mobile-adapter/generate.mjs
export const RELEASE_NOTES_VERSION = "0.1.27";
export const RELEASE_NOTES_ZH = "- 修复通过桌面中继连接 SSH/WSL 服务器时，原生对话（Antigravity、Claude、Codex、Gemini）、文件浏览与预览、Git 源码管理及 Bot 操作未按 `executionHost` 正确路由的问题（#24，感谢 @F1yingWhite）。\n- 修复在桌面中继 SSH 服务器与本地桌面工作区之间切换时，旧的 `selectedExecutionHost` 残留导致跨主机错路由的问题。";
export const RELEASE_NOTES_EN = "- Fixed routing for structured chats (Antigravity, Claude, Codex, Gemini), Files browsing and preview, Source Control, and Bot actions on desktop-relayed SSH/WSL servers via `executionHost` (#24, thanks @F1yingWhite).\n- Fixed stale `selectedExecutionHost` state overriding workspace routing when switching between relayed SSH servers and local desktop workspaces.";
