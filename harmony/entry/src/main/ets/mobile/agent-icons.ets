export const AGENT_ICONS: Record<string, Resource> = {
  'codex': $r('app.media.agent_codex'),
  'claude': $r('app.media.agent_claude'),
  'claude-agent-teams': $r('app.media.agent_claude'),
  'openclaude': $r('app.media.agent_openclaude'),
  'grok': $r('app.media.agent_grok'),
  'copilot': $r('app.media.agent_copilot'),
  'opencode': $r('app.media.agent_opencode'),
  'opencode2': $r('app.media.agent_opencode'),
  'mimo-code': $r('app.media.agent_mimo_code'),
  'minimax-code': $r('app.media.agent_minimax_code'),
  'ante': $r('app.media.agent_ante'),
  'trae': $r('app.media.agent_trae'),
  'prime-agent': $r('app.media.agent_prime_agent'),
  'codebuddy': $r('app.media.agent_codebuddy'),
  'qoder': $r('app.media.agent_qoder'),
  'qoder-cn': $r('app.media.agent_qoder_cn'),
  'gemini': $r('app.media.agent_gemini'),
  'antigravity': $r('app.media.agent_antigravity'),
  'goose': $r('app.media.agent_goose'),
  'amp': $r('app.media.agent_amp'),
  'kilo': $r('app.media.agent_kilo'),
  'kiro': $r('app.media.agent_kiro'),
  'crush': $r('app.media.agent_crush'),
  'aug': $r('app.media.agent_aug'),
  'autohand': $r('app.media.agent_autohand'),
  'cline': $r('app.media.agent_cline'),
  'codebuff': $r('app.media.agent_codebuff'),
  'freebuff': $r('app.media.agent_freebuff'),
  'command-code': $r('app.media.agent_command_code'),
  'continue': $r('app.media.agent_continue'),
  'cursor': $r('app.media.agent_cursor'),
  'droid': $r('app.media.agent_droid'),
  'kimi': $r('app.media.agent_kimi'),
  'mistral-vibe': $r('app.media.agent_mistral_vibe'),
  'qwen-code': $r('app.media.agent_qwen_code'),
  'rovo': $r('app.media.agent_rovo'),
  'hermes': $r('app.media.agent_hermes'),
  'devin': $r('app.media.agent_devin'),
  'muse': $r('app.media.agent_muse'),
  'dsh': $r('app.media.agent_dsh'),
  'reasonix': $r('app.media.agent_reasonix'),
  'zcode': $r('app.media.agent_zcode'),
  'openclaw': $r('app.media.agent_openclaw'),
  'jcode': $r('app.media.agent_jcode'),
  'dsb': $r('app.media.agent_dsh'),
  'deepseek': $r('app.media.agent_dsh'),
  'opencode-go': $r('app.media.agent_opencode'),
  'minimax': $r('app.media.agent_minimax'),
  'claude-code': $r('app.media.agent_claude'),
  'claudecode': $r('app.media.agent_claude'),
  'codex-cli': $r('app.media.agent_codex'),
  'openai': $r('app.media.agent_codex'),
  'gemini-cli': $r('app.media.agent_gemini'),
  'opencode-cli': $r('app.media.agent_opencode'),
  'github-copilot': $r('app.media.agent_copilot'),
  'cursor-agent': $r('app.media.agent_cursor')
};

export function resolveAgentIcon(agentOrProvider: string): Resource | undefined {
  const raw = agentOrProvider.trim().toLowerCase();
  if (!raw) {
    return undefined;
  }
  const direct = AGENT_ICONS[raw];
  if (direct) {
    return direct;
  }
  const normalized = raw.replace(/[\s_]+/g, '-');
  const byNormalized = AGENT_ICONS[normalized];
  if (byNormalized) {
    return byNormalized;
  }
  const strippedDigits = normalized.replace(/\d+$/, '');
  if (AGENT_ICONS[strippedDigits]) {
    return AGENT_ICONS[strippedDigits];
  }
  const strippedSuffix = strippedDigits.replace(/-(cli|code|agent)$/, '');
  return AGENT_ICONS[strippedSuffix];
}
