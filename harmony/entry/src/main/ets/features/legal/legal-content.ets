import { getHarmonyLocale } from '../../i18n/harmony-i18n';

export type LegalDocumentKind = 'privacy' | 'terms';

export interface LegalDocumentSection {
  heading: string;
  body: string;
}

export interface LegalDocumentContent {
  title: string;
  subtitle: string;
  effectiveDate: string;
  sections: LegalDocumentSection[];
}

export interface PrivacyConsentCopy {
  title: string;
  subtitle: string;
  summaryLead: string;
  highlights: string[];
  promptPrefix: string;
  privacyLinkLabel: string;
  andLabel: string;
  termsLinkLabel: string;
  promptSuffix: string;
  agreeLabel: string;
  declineLabel: string;
}

export interface AboutLegalCopy {
  sectionTitle: string;
  privacyTitle: string;
  privacySubtitle: string;
  termsTitle: string;
  termsSubtitle: string;
  closeLabel: string;
}

export function isChineseLocale(locale?: string): boolean {
  const target = (locale ?? getHarmonyLocale()).trim().toLowerCase();
  return target.startsWith('zh');
}

const PRIVACY_CONSENT_ZH: PrivacyConsentCopy = {
  title: '隐私政策与用户协议提示',
  subtitle: 'PodPilot（io.github.warecast.nextorca）',
  summaryLead: '欢迎使用 PodPilot。我们高度重视您的隐私与数据安全，坚持本地优先（Local-First）原则。在您继续使用前，请阅读并确认以下核心要点：',
  highlights: [
    '本地优先与零中心化内容采集：PodPilot 仅作为连接您自有桌面端工作区的移动控制端，不运营云端大模型推理服务，不向开发者服务器上传终端会话、AI 对话内容、项目代码或配对凭据。',
    '最小化权限说明：应用仅在必要场景使用网络访问（INTERNET）、网络状态检测（GET_NETWORK_INFO）、触感反馈（VIBRATE）、本地生物特征解锁（ACCESS_BIOMETRIC）、握持姿态感知（DETECT_GESTURE）及用户主动触发的语音听写（MICROPHONE）共 6 项常规权限。',
    '诊断日志默认关闭：本地诊断日志与崩溃信息采集默认关闭（opt-in），仅在您同意本政策并在「设置 → 诊断与反馈」手动开启后于设备本地留存，未同意前不会初始化采集服务。'
  ],
  promptPrefix: '点击「同意并继续」即表示您已完整阅读并同意',
  privacyLinkLabel: '《隐私政策》',
  andLabel: '与',
  termsLinkLabel: '《用户协议》',
  promptSuffix: '。如您暂不同意，应用将不会收集或初始化相关服务并立即退出。',
  agreeLabel: '同意并继续',
  declineLabel: '暂不同意并退出'
};

const PRIVACY_CONSENT_EN: PrivacyConsentCopy = {
  title: 'Privacy Policy & Terms of Service',
  subtitle: 'PodPilot (io.github.warecast.nextorca)',
  summaryLead: 'Welcome to PodPilot. We follow a strict local-first architecture to protect your privacy and workspace data. Before continuing, please review the key points below:',
  highlights: [
    'Local-First Architecture: PodPilot connects directly to your self-hosted desktop workspace. We do not operate cloud LLM inference services or upload terminal sessions, AI chats, source code, or pairing credentials to developer servers.',
    'Minimal Permissions (6 Total): Only network access (INTERNET), network state monitoring (GET_NETWORK_INFO), local haptics (VIBRATE), optional biometric lock (ACCESS_BIOMETRIC), local holding-hand gesture adaptation (DETECT_GESTURE), and user-initiated speech dictation (MICROPHONE) are used when needed.',
    'Diagnostic Logging Off by Default: Local diagnostic logs and fault capture are disabled by default (opt-in) and never initialized prior to your consent. You can enable, disable, or clear local logs anytime in Settings.'
  ],
  promptPrefix: 'By tapping "Agree and Continue", you acknowledge that you have read and agree to the ',
  privacyLinkLabel: 'Privacy Policy',
  andLabel: ' and ',
  termsLinkLabel: 'Terms of Service',
  promptSuffix: '. If you disagree, the app will exit without initializing diagnostic collection.',
  agreeLabel: 'Agree and Continue',
  declineLabel: 'Disagree and Exit'
};

const ABOUT_LEGAL_ZH: AboutLegalCopy = {
  sectionTitle: '隐私与法律协议',
  privacyTitle: '隐私政策',
  privacySubtitle: '查看权限说明、本地优先原则与诊断日志采集规则',
  termsTitle: '用户协议',
  termsSubtitle: '查看服务说明、开源许可与使用规范',
  closeLabel: '关闭'
};

const ABOUT_LEGAL_EN: AboutLegalCopy = {
  sectionTitle: 'Privacy & Legal',
  privacyTitle: 'Privacy Policy',
  privacySubtitle: 'Permissions, local-first data handling, and opt-in diagnostics',
  termsTitle: 'Terms of Service',
  termsSubtitle: 'Service scope, open-source license, and user responsibilities',
  closeLabel: 'Close'
};

const PRIVACY_POLICY_ZH: LegalDocumentContent = {
  title: 'PodPilot 隐私政策',
  subtitle: '应用包名：io.github.warecast.nextorca',
  effectiveDate: '生效日期：2026 年 12 月 12 日',
  sections: [
    {
      heading: '一、核心原则与信息收集说明',
      body: 'PodPilot 是面向个人开发者的本地优先（Local-First）移动伴侣客户端，用于远程查看与操控用户自有桌面端 Orca / PodPilot 工作区。\n\n开发者不运营中心化云端账号系统，也不运营公网大模型推理服务。您的终端会话内容、AI 对话消息、代码仓库文件、工作区配置及设备配对密钥均仅在您的移动设备与您授权的个人桌面端之间传输，或保存在移动设备本地应用沙箱中，不会上传至开发者服务器。'
    },
    {
      heading: '二、系统权限使用清单（共 6 项）',
      body: '1. ohos.permission.INTERNET（网络访问）：用于在局域网直连、私有组网通道或加密中继通道中与您已配对的个人桌面端通信。内嵌私有组网组件（liborca_tsnet.so）仅在应用沙箱用户态运行并连接您的私人工作区，不提供公网代理或跨境流量转发服务。\n\n2. ohos.permission.GET_NETWORK_INFO（获取网络状态）：用于监听 Wi-Fi / 蜂窝网络切换事件，以便在网络变化时自动恢复与桌面端的连接。\n\n3. ohos.permission.VIBRATE（振动反馈）：用于在终端按键、审批操作与消息提示时提供本地触感反馈，可在「设置 → 通用 / 辅助体验」中关闭。\n\n4. ohos.permission.ACCESS_BIOMETRIC（生物特征认证）：仅当您在「设置 → 安全」中手动开启生物特征锁时使用。指纹或面容验证全程由 HarmonyOS 系统 UserAuthenticationKit 在本地安全环境完成，本应用无法读取、存储或上传任何生物特征数据。\n\n5. ohos.permission.DETECT_GESTURE（姿态感知）：用于感知设备左右手握持姿态以自适应界面交互布局（如悬浮栏左右手位置调整），仅在设备本地处理，不会采集、存储或上传任何传感器数据。\n\n6. ohos.permission.MICROPHONE（麦克风）：仅在您主动点击输入框语音听写按钮时请求授权并调用系统 CoreSpeechKit 进行语音转文字。本应用不留存原始录音文件，也不向开发者服务器上传任何语音音频。'
    },
    {
      heading: '三、本地诊断日志与故障信息（默认关闭）',
      body: '为协助排查崩溃或连接异常，PodPilot 提供本地诊断日志与故障捕获能力（基于系统 errorManager 与 hiAppEvent）。\n\n该功能默认关闭（opt-in）：在您首次同意本隐私政策前，应用不会初始化诊断日志服务、不会创建日志文件、也不会注册系统异常监听；即使在您同意本隐私政策后，诊断日志仍保持关闭状态，仅当您在「设置 → 诊断与反馈」中手动开启开关时，才会在设备本地沙箱留存脱敏后的运行日志与异常摘要。您可以随时关闭开关并一键清除全部本地日志；日志仅在您主动点击导出或分享时由系统分享面板交由您处理。'
    },
    {
      heading: '四、数据存储、安全与您的权利',
      body: '• 本地存储：已配对主机信息、会话草稿与应用偏好设置仅保存在 HarmonyOS 应用私有沙箱（ArkData Preferences 与受保护本地存储）中。\n• 数据控制：您可以通过解除主机配对、清除本地诊断日志或卸载应用，随时彻底删除全部本地存储数据。\n• 未成年人保护：本应用主要面向具备开发能力的技术用户，不会主动向未成年人收集任何个人信息。'
    },
    {
      heading: '五、政策更新与联系我们',
      body: '随着应用功能演进，我们可能会对本隐私政策进行适时修订并在应用内展示更新版本。如您对本隐私政策或本地数据处理有任何疑问，请通过开源仓库主页与维护者联系：\nhttps://github.com/F1yingWhite/next-orca-harmony'
    }
  ]
};

const PRIVACY_POLICY_EN: LegalDocumentContent = {
  title: 'PodPilot Privacy Policy',
  subtitle: 'Bundle Name: io.github.warecast.nextorca',
  effectiveDate: 'Effective Date: December 12, 2026',
  sections: [
    {
      heading: '1. Local-First Principle & Data Collection',
      body: 'PodPilot is a local-first mobile companion client designed for developers to monitor and control their self-hosted desktop Orca / PodPilot workspaces.\n\nWe do not operate a centralized user account backend or cloud LLM inference service. Terminal sessions, AI chat transcripts, repository files, workspace configurations, and pairing credentials remain strictly between your mobile device and your own authorized desktop hosts, stored only inside your device app sandbox.'
    },
    {
      heading: '2. Permissions Used (6 Permissions Total)',
      body: '1. ohos.permission.INTERNET: Used to communicate with your paired desktop workspaces over LAN, private mesh, or encrypted relay channels. The embedded private mesh component (liborca_tsnet.so) runs strictly in app-sandboxed userspace to reach your own paired desktop and does not provide public proxy services.\n\n2. ohos.permission.GET_NETWORK_INFO: Used to detect Wi-Fi and cellular connectivity transitions so active desktop connections can recover smoothly.\n\n3. ohos.permission.VIBRATE: Used for local tactile feedback on terminal keys, approvals, and interactions. You can disable haptics in Settings.\n\n4. ohos.permission.ACCESS_BIOMETRIC: Used only if you manually enable Biometric Lock in Settings -> Security. Authentication is handled locally by HarmonyOS UserAuthenticationKit; PodPilot never accesses, stores, or transmits biometric templates.\n\n5. ohos.permission.DETECT_GESTURE: Used to detect left/right-hand holding posture for adaptive UI layout (such as floating action bar alignment). Processing occurs strictly on-device without storing or uploading sensor data.\n\n6. ohos.permission.MICROPHONE: Requested only when you actively trigger voice dictation in the composer, processed via HarmonyOS CoreSpeechKit. PodPilot does not store raw audio recordings or upload audio to developer servers.'
    },
    {
      heading: '3. Local Diagnostic Logs & Fault Capture (Opt-In)',
      body: 'PodPilot includes optional local diagnostic logging and fault capture (via HarmonyOS errorManager and hiAppEvent) to help troubleshoot connection or crash issues.\n\nDiagnostic logging is disabled by default (opt-in). Before you accept this Privacy Policy, diagnostic collection is never initialized, no log files are created, and no fault watchers are registered. Even after consenting, logging remains off unless you explicitly turn it on in Settings -> Diagnostics. You may disable logging and delete all local logs at any time; logs leave your device only when you explicitly choose to export or share them.'
    },
    {
      heading: '4. Local Storage, Security & Your Rights',
      body: '• Local Storage: Paired host records, drafts, and preferences are stored solely in your HarmonyOS app sandbox (ArkData Preferences and local files).\n• Your Control: You can unpair hosts, clear diagnostic logs, or uninstall the app at any time to permanently erase all local data.\n• Children Privacy: This developer tool is not directed at children under the age of 13 (or the equivalent minimum age in your jurisdiction).'
    },
    {
      heading: '5. Policy Updates & Contact',
      body: 'We may update this Privacy Policy as features evolve and make the latest version available inside the app. For questions or privacy inquiries, please contact the maintainers via our repository:\nhttps://github.com/F1yingWhite/next-orca-harmony'
    }
  ]
};

const TERMS_OF_SERVICE_ZH: LegalDocumentContent = {
  title: 'PodPilot 用户协议',
  subtitle: '应用包名：io.github.warecast.nextorca',
  effectiveDate: '生效日期：2026 年 12 月 12 日',
  sections: [
    {
      heading: '一、协议接受与适用范围',
      body: '欢迎使用 PodPilot（包名：io.github.warecast.nextorca）。本协议是您与 PodPilot 开源项目维护者之间就下载、安装、使用本 HarmonyOS 客户端软件所订立的协议。您点击「同意并继续」或实际使用本应用，即表示您已阅读并同意受本协议与《隐私政策》的约束。'
    },
    {
      heading: '二、软件功能与服务性质',
      body: 'PodPilot 是用于连接和管理用户自有桌面端工作区的开源客户端工具，提供设备配对、终端交互、AI 会话查看与审批、工作区浏览等能力。本应用本身不提供云端算力、不托管第三方大模型账号，也不对您桌面端运行的具体命令行工具或 AI 代理输出负责。'
    },
    {
      heading: '三、用户行为规范与安全责任',
      body: '• 您应确保仅将本应用连接至您拥有合法访问权与操作权的桌面端主机及代码仓库。\n• 请妥善保管配对码、设备访问令牌及桌面端凭据，建议在公共或共享使用设备时于「设置 → 安全」启用生物特征锁。\n• 您不得利用本应用从事任何违反适用法律法规、侵犯他人知识产权或未经授权访问他人计算机系统的行为。'
    },
    {
      heading: '四、开源许可与免责声明',
      body: 'PodPilot 客户端软件依据 MIT 开源协议分发（遵循仓库内 LICENSE 文件）。在适用法律允许的最大范围内，本软件按「现状」（AS IS）提供，不附带任何明示或暗示的适销性、特定用途适用性或不侵权担保。因网络波动、第三方工具变更或用户自身配置/操作导致的数据损失或业务中断，由用户自行承担风险。'
    },
    {
      heading: '五、协议变更与联系方式',
      body: '维护者可根据版本迭代与法律法规要求更新本协议，并在应用内「设置 → 关于」提供最新文本查阅。若您对本协议有任何疑问或建议，请访问项目仓库反馈：\nhttps://github.com/F1yingWhite/next-orca-harmony'
    }
  ]
};

const TERMS_OF_SERVICE_EN: LegalDocumentContent = {
  title: 'PodPilot Terms of Service',
  subtitle: 'Bundle Name: io.github.warecast.nextorca',
  effectiveDate: 'Effective Date: December 12, 2026',
  sections: [
    {
      heading: '1. Acceptance of Terms',
      body: 'By tapping "Agree and Continue" or using PodPilot (io.github.warecast.nextorca), you agree to be bound by these Terms of Service and the PodPilot Privacy Policy. If you do not agree, please exit and uninstall the application.'
    },
    {
      heading: '2. Scope of the Application',
      body: 'PodPilot is an open-source HarmonyOS companion client for pairing with and controlling your self-hosted desktop workspaces, including terminal sessions, agent approvals, and workspace file browsing. PodPilot does not provide hosted compute or cloud AI inference services and is not responsible for outputs produced by third-party tools or models running on your desktop.'
    },
    {
      heading: '3. User Responsibilities & Security',
      body: '• You represent that you have authorization to access every desktop host, repository, and service you connect through PodPilot.\n• You are responsible for safeguarding your pairing codes, device tokens, and device access (we recommend enabling Biometric Lock in Settings -> Security).\n• You must not use PodPilot for unlawful activities, unauthorized system access, or infringement of third-party rights.'
    },
    {
      heading: '4. Open-Source License & Disclaimer',
      body: 'PodPilot is distributed under the MIT License as documented in the repository. To the maximum extent permitted by applicable law, the software is provided "AS IS" without warranties of any kind, express or implied, including merchantability, fitness for a particular purpose, or non-infringement. Maintainability of network links and consequences of commands executed on your hosts remain your responsibility.'
    },
    {
      heading: '5. Updates & Contact',
      body: 'We may update these Terms of Service when necessary and provide the current version in Settings -> About. Questions or feedback can be submitted via:\nhttps://github.com/F1yingWhite/next-orca-harmony'
    }
  ]
};

export function getPrivacyConsentCopy(locale?: string): PrivacyConsentCopy {
  return isChineseLocale(locale) ? PRIVACY_CONSENT_ZH : PRIVACY_CONSENT_EN;
}

export function getAboutLegalCopy(locale?: string): AboutLegalCopy {
  return isChineseLocale(locale) ? ABOUT_LEGAL_ZH : ABOUT_LEGAL_EN;
}

export function getLegalDocument(kind: LegalDocumentKind, locale?: string): LegalDocumentContent {
  const zh = isChineseLocale(locale);
  if (kind === 'terms') {
    return zh ? TERMS_OF_SERVICE_ZH : TERMS_OF_SERVICE_EN;
  }
  return zh ? PRIVACY_POLICY_ZH : PRIVACY_POLICY_EN;
}
