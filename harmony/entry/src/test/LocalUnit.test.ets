import { TerminalSessionService } from '../main/ets/application/terminal-session-service';
import { phoneKey, phoneKeyRows, terminalGrid, terminalChatAction, selectBulkCloseTabs, buildMobileQuickCommandLaunch, activeSessionTabOf, computerSections, vpnCandidates, workerFrame, approvalCards, approvalRequest, createChatParams, messageRequest, MessageAttachmentRef, SmartKey, smartKeys, createTerminal } from '../main/ets/mobile/orca-mobile';
import { describe, it, expect } from '@ohos/hypium';
import { parsePairingCode } from '../main/ets/security/pairing-codec';
import { concat, fromBase64, fromUtf8, toBase64, utf8 } from '../main/ets/security/byte-codec';
import { evaluateCompat } from '../main/ets/protocol/protocol-version';
import { readResult, readTerminalAccepted, readWorktrees, RpcFailure, RpcRefusal, RpcResponse } from '../main/ets/protocol/reply-readers';
import { DirectTransport, StreamListener } from '../main/ets/transport/direct-transport';
import { SendOutcome, SessionCommandService } from '../main/ets/application/session-command-service';
import { ChatAgentSenderInfo, ChatRow, ChatToolItem } from '../main/ets/application/chat-transcript';
import {
  buildCollapsedChatTimeline,
  ChatTimelineEntry,
  timelineEntryEquals
} from '../main/ets/features/session/chat-turn-collapse';

interface TabChoice { id:string; isActive:boolean; }

class FakeTransport extends DirectTransport {
  readonly calls: Record<string, Object>[] = [];
  active: number = 0;
  maxActive: number = 0;
  failUnknown: boolean = false;

  request(method: string, params?: Object, listener?: StreamListener): Promise<RpcResponse> {
    this.calls.push(params as Record<string, Object>);
    if (this.failUnknown) {
      return Promise.reject(new RpcRefusal('missing ack', 'timeout', true));
    }
    this.active++;
    this.maxActive = Math.max(this.maxActive, this.active);
    return new Promise<RpcResponse>((resolve) => {
      setTimeout(() => {
        this.active--;
        const response = new RpcResponse();
        response.id = 'fake';
        response.ok = true;
        response.result = JSON.parse('{"send":{"accepted":true}}') as Object;
        resolve(response);
      }, 2);
    });
  }
}

class ViewportTransport extends DirectTransport {
  listener:StreamListener=()=>{};
  readonly viewports:number[]=[];
  subscribe(_method:string,_params:Object,listener:StreamListener):string {
    this.listener=listener;
    listener({'type':'scrollback','cols':120,'rows':45,'serialized':'first'});
    return 'test-viewport';
  }
  async request(_method:string,params?:Object):Promise<RpcResponse> {
    const viewport=(params as Record<string,Object>)['viewport'] as Record<string,Object>;
    this.viewports.push(Number(viewport['rows']));
    const result=new RpcResponse(); result.ok=true; result.result=JSON.parse('{"updated":true,"applied":true}') as Object;
    return result;
  }
  async unsubscribe(_requestId:string):Promise<void>{}
}

function pairingFixture(): string {
  const offer: Record<string, Object> = {
    'v': 2,
    'endpoint': 'ws://192.168.1.20:6768',
    'deviceToken': 'one-time-ticket',
    'publicKeyB64': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='
  };
  const encoded = toBase64(utf8(JSON.stringify(offer)));
  return encoded.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export default function localUnitTest(): void {
  describe('C3_C4 protocol and write safety', () => {
    it('C4 applies geometry-only resize without erasing the terminal and coalesces changed phone dimensions',0,async()=>{
      const client=new ViewportTransport();
      const service=new TerminalSessionService();
      const frames:Record<string,Object>[]=[];
      service.onFrame=(cmd:Record<string,Object>)=>{frames.push(cmd);};
      const grid=terminalGrid(8,16,384,640);
      await service.open(client,'t',grid.cols,grid.rows,1);
      client.listener({'type':'resized','cols':48,'rows':40,'displayMode':'phone'});
      const last=frames[frames.length-1];
      expect(last['type']).assertEqual('resize');
      expect(last['cols']).assertEqual(48);
      const first=service.fit('t',48,24);
      await service.fit('t',48,18);
      await first;
      await service.fit('t',48,18);
      expect(client.viewports.join(',')).assertEqual('24,18');
      await service.close();
    });
    it('C6 keeps the installed Android toolbar order and encodes expanded keys',0,()=>{
      expect(phoneKeyRows.main.join(',')).assertEqual('arrowUp,arrowDown,backspace,enter');
      expect(phoneKeyRows.shortcuts.slice(0,3).join(',')).assertEqual('ctrlC,ctrlD,ctrlZ');
      expect(phoneKey('c',true).bytes).assertEqual('\x03');
      expect(phoneKey('f12').bytes).assertEqual('\x1b[24~');
    });
    it('C6 terminal menu preserves pinned tabs and quick command delivery',0,()=>{
      const tabs:TabChoice[] = JSON.parse('[{"id":"active"},{"id":"pin","isPinned":true},{"id":"dirty","isDirty":true},{"id":"close"}]');
      const eligible=selectBulkCloseTabs(tabs,'active');
      expect(eligible.length).assertEqual(1);
      expect(eligible[0].id).assertEqual('close');
      const raw:Record<string,Object>={'command':'pwd','appendEnter':false,'label':'Print directory','id':'cmd'};
      expect(buildMobileQuickCommandLaunch(raw)?.options.initialPrompt).assertEqual('pwd');
      const shell:Record<string,Object>={'type':'terminal','terminal':'test'};
      expect(terminalChatAction(shell,[],true)).assertEqual('');
    });
    it('C6 opens the current mobile session tab or the first available one', 0, () => {
      const first: TabChoice = { id:'one', isActive:false };
      const active: TabChoice = { id:'two', isActive:true };
      expect(activeSessionTabOf([first,active])?.id).assertEqual('two');
      expect(activeSessionTabOf([first])?.id).assertEqual('one');
      const empty:TabChoice[]=[];
      expect(activeSessionTabOf(empty)===null).assertTrue();
    });
    it('C6 renders the live workspace card and preserves its exact agent pane', 0, () => {
      const agent:Record<string,Object> = {'paneKey':'pane-two','agentType':'codex','state':'done','conversationName':'中文会话','stateStartedAt':Date.now()};
      const row:Record<string,Object> = {'worktreeId':'workspace','repoId':'repo','repo':'project','path':'/project','branch':'refs/heads/main',
        'displayName':'Example','liveTerminalCount':2,'hasAttachedPty':true,'unread':true,'isPinned':true,'sidebarStatus':'done','agents':[agent]};
      const ui:Record<string,Object>={'ui':JSON.parse('{"groupBy":"none","worktreeCardProperties":["inline-agents","host","pr","branch"]}') as Object};
      const empty:Record<string,Object>={};
      const platform:Record<string,Object>={'platform':'darwin'};
      const cards=computerSections([row],'',ui,empty,[],platform);
      const card=cards[0].cards[0];
      expect(card.unread).assertTrue();
      expect(card.count).assertEqual(2);
      expect(card.state).assertEqual('done');
      expect(card.meta).assertEqual('main');
      expect(card.agents[0].agent).assertEqual('codex');
      expect(card.agents[0].pane).assertEqual('pane-two');
      expect(card.agents[0].title).assertEqual('中文会话');
      expect(computerSections([row],'',ui,empty,['workspace'],platform).length).assertEqual(0);
    });
    it('C4 preserves split Chinese bytes and applies terminal cursor movement', 0, async () => {
      const bytes = new Uint8Array([0xE4, 0xB8, 0xAD, 0xE6, 0x96, 0x87, 0xF0, 0x9F, 0x98, 0x80]);
      expect(utf8('').length).assertEqual(0);
      for (let split = 1; split < bytes.length; split++) {
        expect(fromUtf8(concat([bytes.slice(0, split), bytes.slice(split)]))).assertEqual('中文😀');
      }
      const visible = await new Promise<string>((resolve) => {
        const terminal = createTerminal(24, 2, (text: string) => {
          resolve(text);
          terminal.dispose();
        });
        terminal.write('旧行\r\x1b[2K\x1b[32m中文😀\x1b[0m');
      });
      expect(visible).assertEqual('中文😀');
    });

    it('C3 binds card decisions to the current prompt revision and fence', 0, () => {
      const page = JSON.parse('{"items":[{"itemId":"req","sequence":1,"revision":2,"body":{"kind":"approval","title":"Read notes?","detail":"notes.md","options":[{"id":"yes","label":"Allow"}],"resolution":{"state":"pending"}}}],"actionablePromptIds":["req"]}') as Record<string,Object>;
      const cards = approvalCards(page);
      expect(cards.length).assertEqual(1);
      expect(cards[0].options[0].send).assertEqual('yes');
      const wire = approvalRequest('chat',7,cards[0].itemId,cards[0].revision,'yes','00000000-0000-4000-8000-000000000001') as Record<string,Object>;
      expect(wire['expectedRevision']).assertEqual(2);
      expect((wire['envelope'] as Record<string,Object>)['expectedRuntimeFence']).assertEqual(7);
      page['actionablePromptIds'] = new Array<string>();
      expect(approvalCards(page).length).assertEqual(0);
    });
    it('C3 offers only the open worker decisions returned by the host', 0, () => {
      const frame=JSON.parse('{"type":"approval","entry":{"at":"2026-01-01","approval":{"v":1,"approvalId":"p","state":"open","worker":{"handle":"w","dispatchId":"d","taskId":"t"},"summary":{"title":"Read file?","detail":"notes.md","reason":"Review"},"allowedActions":["deny"]},"worker":{"partyKey":"w","role":"worker","label":"Reader","agentKind":"codex","status":"waiting"}}}') as Record<string,Object>;
      const card=workerFrame(frame).card;
      expect(card?.dispatch).assertEqual('d');
      expect(card?.options.length).assertEqual(1);
      expect(card?.options[0].send).assertEqual('deny');
      const entry=frame['entry'] as Record<string,Object>;
      const approval=entry['approval'] as Record<string,Object>;
      approval['state']='answered';
      expect(workerFrame(frame).type).assertEqual('skip');
    });
    it('C4 picks the authenticated desktop Tailscale suggestions', 0, () => {
      const reply=JSON.parse('{"v":1,"endpoints":["ws://192.168.1.2:6768","ws://100.72.0.2:6768","wss://desktop.tailnet.ts.net","ws://100.200.1.2:6768"]}') as Object;
      const candidates=vpnCandidates(reply);
      expect(candidates.length).assertEqual(2);
      expect(candidates[0]).assertEqual('ws://100.72.0.2:6768');
    });
    it('C4 creates a structured chat and uses upstream Codex permission keys', 0, () => {
      const id = '00000000-0000-4000-8000-000000000001';
      const request = createChatParams('workspace','codex',id,id) as Record<string,Object>;
      expect(request['worktree']).assertEqual('id:workspace');
      expect((request['envelope'] as Record<string,Object>)['sessionId']).assertEqual(id);
      const tab = JSON.parse('{"type":"terminal","title":"Codex","terminal":"term","agentStatus":{"agentType":"codex","state":"blocked","toolName":"exec_command"}}') as Record<string,Object>;
      expect(smartKeys(tab).some((key: SmartKey) => key.id === 'yes')).assertFalse();
      const status = tab['agentStatus'] as Record<string,Object>;
      status['interactivePrompt'] = '{"approval":{"tool":"exec_command"}}';
      const keys = smartKeys(tab);
      expect(keys.some((key: SmartKey) => key.id === 'yes' && key.writes[0] === 'y')).assertTrue();
    });

    it('C3 parses direct base64url and deep-link pairing offers', 0, () => {
      const code = pairingFixture();
      const padded = code.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(code.length / 4) * 4, '=');
      expect(JSON.parse(fromUtf8(fromBase64(padded)))['v']).assertEqual(2);
      expect(fromBase64('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=').length).assertEqual(32);
      expect(parsePairingCode(code)?.endpoint).assertEqual('ws://192.168.1.20:6768');
      expect(parsePairingCode(`orca://pair?code=${encodeURIComponent(code)}`)?.deviceToken).assertEqual('one-time-ticket');
      expect(parsePairingCode('not-a-code')).assertNull();
    });

    it('C3 rejects relay offers in the direct-only first version', 0, () => {
      const code = pairingFixture();
      const padded = code.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(code.length / 4) * 4, '=');
      const value: Record<string, Object> = JSON.parse(fromUtf8(fromBase64(padded)));
      value['relay'] = JSON.parse('{"v":1}') as Object;
      const encoded = toBase64(utf8(JSON.stringify(value)));
      expect(parsePairingCode(encoded)).assertNull();
    });

    it('C4 enforces both protocol compatibility floors', 0, () => {
      expect(evaluateCompat(3, 3).compatible).assertTrue();
      expect(evaluateCompat(1, 3).reason).assertEqual('desktop-too-old');
      expect(evaluateCompat(3, 4).reason).assertEqual('mobile-too-old');
    });

    it('C3 requires explicit terminal acceptance and valid worktree identities', 0, () => {
      const response = new RpcResponse();
      response.ok = true;
      response.result = JSON.parse('{"send":{"accepted":false}}') as Object;
      expect(readTerminalAccepted(response)).assertFalse();
      response.result = JSON.parse('{"worktrees":[{"worktreeId":"w-1"},{"name":"missing-id"}]}') as Object;
      expect(readWorktrees(response).length).assertEqual(1);
    });

    it('F-02 rejects mutation RPC responses when ok is false', 0, () => {
      const response = new RpcResponse();
      response.id = 'commit-1';
      response.ok = false;
      const err: RpcFailure = new RpcFailure();
      err.code = 'CONFLICT';
      err.message = 'Nothing to commit';
      response.error = err;
      let threw = false;
      try {
        readResult(response);
      } catch (e) {
        threw = e instanceof RpcRefusal;
      }
      expect(threw).assertTrue();
    });

    it('F-01 encodes structured image-ref blocks when messageRequest carries attachments', 0, () => {
      const refs: MessageAttachmentRef[] = [
        { path: '/tmp/agent-session-attachments/shot.png', previewUri: 'file://shot.png' }
      ];
      const wire = messageRequest('sess-1', 3, 'See image', '00000000-0000-4000-8000-000000000002', refs) as Record<string, Object>;
      const body = wire['body'] as Record<string, Object>;
      const blocks = body['blocks'] as Record<string, Object>[];
      expect(blocks.length).assertEqual(2);
      expect(blocks[0]['type']).assertEqual('text');
      expect(blocks[1]['type']).assertEqual('image-ref');
      expect(blocks[1]['path']).assertEqual('/tmp/agent-session-attachments/shot.png');
    });

    it('C3 serializes writes and preserves the exact approval sequence', 0, async () => {
      const transport = new FakeTransport();
      const service = new SessionCommandService();
      const outcomes = await Promise.all([
        service.sendCommand(transport, 'term-1', 'status', true),
        service.sendApproval(transport, 'term-1', 'y')
      ]);
      expect(transport.maxActive).assertEqual(1);
      expect(transport.calls.length).assertEqual(2);
      expect(transport.calls[1]['text']).assertEqual('y');
      expect(transport.calls[1]['enter']).assertFalse();
      expect(outcomes[0]).assertEqual('accepted');
    });

    it('C3 never replays a write with unknown delivery', 0, async () => {
      const transport = new FakeTransport();
      transport.failUnknown = true;
      const service = new SessionCommandService();
      const outcome: SendOutcome = await service.sendApproval(transport, 'term-1', 'n');
      expect(outcome).assertEqual('unknown');
      expect(transport.calls.length).assertEqual(1);
    });

    it('Issue #2 turn collapse hides settled intermediate steps while preserving conclusion, active turns, and attention rows', 0, () => {
      const doneTool: ChatToolItem = {
        callId: 'c1',
        name: 'Read',
        category: 'read',
        summary: 'a.ts',
        inputDetail: 'a.ts',
        output: 'ok',
        state: 'completed',
        endedAs: 'completed',
        isError: false,
        durationMs: 400
      };
      const runningTool: ChatToolItem = {
        callId: 'c2',
        name: 'Terminal',
        category: 'terminal',
        summary: 'test',
        inputDetail: 'test',
        output: '',
        state: 'running',
        endedAs: '',
        isError: false,
        durationMs: 0
      };

      const rows: ChatRow[] = [
        { id: 'u1', role: 'user', text: 'Fix bug' },
        { id: 'r1', role: 'reasoning', text: 'Thinking' },
        { id: 'a1', role: 'assistant', text: 'Checking file', tools: [doneTool] },
        { id: 'err1', role: 'system', text: 'Lint failed', messageCategory: 'error' },
        { id: 'a2', role: 'assistant', text: 'Done.', turnRecordDurationMs: 12000 },
        { id: 'u2', role: 'user', text: 'Simple?' },
        { id: 'a3', role: 'assistant', text: 'Yes.' },
        { id: 'u3', role: 'user', text: 'Run test' },
        { id: 'a4', role: 'assistant', text: 'Running', tools: [runningTool] }
      ];

      const collapsed = buildCollapsedChatTimeline(rows, {
        isBotSession: false,
        isSessionWorking: true,
        expandedTurnKeys: new Set<string>(),
        alwaysShowFullMessages: false
      });

      const keys = collapsed.map((e) => e.entryKey);
      // Turn 1: u1, turnSummary:u1, err1 (error never hidden), a2 (final conclusion). r1 & a1 are collapsed.
      // Turn 2: u2, a3 (no intermediate steps -> no summary bar).
      // Turn 3: u3, a4 (running tool + working session -> kept expanded, no summary bar).
      expect(keys.join(',')).assertEqual('u1,turnSummary:u1,err1,a2,u2,a3,u3,a4');
      expect(collapsed[1].toolCount).assertEqual(1);
      expect(collapsed[1].durationMs).assertEqual(12000);
      expect(collapsed[1].expanded).assertFalse();

      const settledRows: ChatRow[] = [
        { id: 'u1', role: 'user', text: 'Fix bug' },
        { id: 'r1', role: 'reasoning', text: 'Thinking' },
        { id: 'a1', role: 'assistant', text: 'Checking file', tools: [doneTool] },
        { id: 'err1', role: 'system', text: 'Lint failed', messageCategory: 'error' },
        { id: 'a2', role: 'assistant', text: 'Done.', turnRecordDurationMs: 12000 },
        { id: 'u2', role: 'user', text: 'Simple?' },
        { id: 'a3', role: 'assistant', text: 'Yes.' },
        { id: 'u3', role: 'user', text: 'Run test' },
        { id: 'a4', role: 'assistant', text: 'Finished', tools: [doneTool] }
      ];

      const expanded = buildCollapsedChatTimeline(settledRows, {
        isBotSession: false,
        isSessionWorking: false,
        expandedTurnKeys: new Set<string>(['u1']),
        alwaysShowFullMessages: false
      });
      expect(expanded.map((e) => e.entryKey).join(',')).assertEqual('u1,turnSummary:u1,r1,a1,err1,a2,u2,a3,u3,turnSummary:u3,a4');
      expect(expanded[1].expanded).assertTrue();
      // Settled turn 3 has a single row with a tool + prose -> summary bar + hidden inline tools on a4.
      expect(expanded[expanded.length - 1].hideInlineWorkParts).assertTrue();

      const full = buildCollapsedChatTimeline(settledRows, {
        isBotSession: false,
        isSessionWorking: false,
        expandedTurnKeys: new Set<string>(),
        alwaysShowFullMessages: true
      });
      expect(full.map((e) => e.entryKey).join(',')).assertEqual('u1,r1,a1,err1,a2,u2,a3,u3,a4');
      expect(full[full.length - 1].hideInlineWorkParts).assertFalse();
      expect(full[full.length - 1].suppressInlineWorkSummary).assertTrue();
    });

    it('groups_consecutive_assistant_rows_without_repeating_sender_header', 0, () => {
      const doneTool: ChatToolItem = {
        callId: 'c1',
        name: 'Read',
        category: 'read',
        summary: 'a.ts',
        inputDetail: '',
        output: 'ok',
        state: 'completed',
        endedAs: 'completed',
        isError: false,
        durationMs: 250
      };
      const rows: ChatRow[] = [
        { id: 'u1', role: 'user', text: 'Check repo', timestampMs: 1_000 },
        { id: 'a1', role: 'assistant', text: '', tools: [doneTool], timestampMs: 2_000 },
        { id: 'a2', role: 'assistant', text: 'Inspecting files', timestampMs: 3_000 },
        { id: 'a3', role: 'assistant', text: '', tools: [doneTool], timestampMs: 4_000 },
        { id: 'a4', role: 'assistant', text: 'All clear.', timestampMs: 5_000 }
      ];

      const full = buildCollapsedChatTimeline(rows, {
        isBotSession: true,
        isSessionWorking: false,
        expandedTurnKeys: new Set<string>(),
        alwaysShowFullMessages: true
      });
      expect(full.map((e) => e.entryKey).join(',')).assertEqual('u1,a1,a2,a3,a4');
      expect(full[1].showSenderHeader).assertTrue();
      expect(full[1].isContinuation).assertFalse();
      for (let i = 2; i < full.length; i++) {
        expect(full[i].showSenderHeader).assertFalse();
        expect(full[i].isContinuation).assertTrue();
      }
    });

    it('shows_single_header_on_settled_collapsed_and_expanded_bot_turns', 0, () => {
      const doneTool: ChatToolItem = {
        callId: 'c1',
        name: 'Read',
        category: 'read',
        summary: 'a.ts',
        inputDetail: '',
        output: 'ok',
        state: 'completed',
        endedAs: 'completed',
        isError: false,
        durationMs: 1200
      };
      const rows: ChatRow[] = [
        { id: 'u1', role: 'user', text: 'Summarize', timestampMs: 10_000 },
        { id: 'a1', role: 'assistant', text: 'Reading', tools: [doneTool], timestampMs: 11_000 },
        { id: 'a2', role: 'assistant', text: 'Here is the summary.', timestampMs: 15_000 }
      ];

      const collapsed = buildCollapsedChatTimeline(rows, {
        isBotSession: true,
        isSessionWorking: false,
        expandedTurnKeys: new Set<string>(),
        alwaysShowFullMessages: false
      });
      expect(collapsed.map((e) => e.entryKey).join(',')).assertEqual('u1,turnSummary:u1,a2');
      expect(collapsed[1].showSenderHeader).assertTrue();
      expect(collapsed[1].isContinuation).assertFalse();
      expect(collapsed[2].showSenderHeader).assertFalse();
      expect(collapsed[2].isContinuation).assertTrue();

      const expanded = buildCollapsedChatTimeline(rows, {
        isBotSession: true,
        isSessionWorking: false,
        expandedTurnKeys: new Set<string>(['u1']),
        alwaysShowFullMessages: false
      });
      expect(expanded.map((e) => e.entryKey).join(',')).assertEqual('u1,turnSummary:u1,a1,a2');
      expect(expanded[1].showSenderHeader).assertTrue();
      expect(expanded[1].isContinuation).assertFalse();
      expect(expanded[2].showSenderHeader).assertFalse();
      expect(expanded[2].isContinuation).assertTrue();
      expect(expanded[3].showSenderHeader).assertFalse();
      expect(expanded[3].isContinuation).assertTrue();
    });

    it('hidden_bot_reasoning_at_turn_start_does_not_steal_sender_header', 0, () => {
      const runningTool: ChatToolItem = {
        callId: 'c2',
        name: 'Bash',
        category: 'terminal',
        summary: 'ls',
        inputDetail: '',
        output: '',
        state: 'running',
        endedAs: '',
        isError: false,
        durationMs: 0
      };
      const rows: ChatRow[] = [
        { id: 'u1', role: 'user', text: 'Run check', timestampMs: 1_000 },
        { id: 'r1', role: 'reasoning', text: 'Hidden thought', timestampMs: 2_000 },
        { id: 'a1', role: 'assistant', text: 'Running command', tools: [runningTool], timestampMs: 3_000 },
        { id: 'a2', role: 'assistant', text: 'Still checking', timestampMs: 4_000 }
      ];

      const live = buildCollapsedChatTimeline(rows, {
        isBotSession: true,
        isSessionWorking: true,
        expandedTurnKeys: new Set<string>(),
        alwaysShowFullMessages: false
      });
      expect(live.map((e) => e.entryKey).join(',')).assertEqual('u1,r1,a1,a2');
      expect(live[1].showSenderHeader).assertFalse();
      expect(live[1].isContinuation).assertTrue();
      expect(live[2].showSenderHeader).assertTrue();
      expect(live[2].isContinuation).assertFalse();
      expect(live[3].showSenderHeader).assertFalse();
      expect(live[3].isContinuation).assertTrue();
    });

    it('resets_sender_header_across_barriers_senders_unread_and_time_gaps', 0, () => {
      const mailSender: ChatAgentSenderInfo = {
        name: 'Reviewer',
        agent: 'codex',
        relation: 'worker',
        host: '',
        isBot: true,
        dispatchId: 'd1'
      };
      const rows: ChatRow[] = [
        { id: 'a1', role: 'assistant', text: 'First', timestampMs: 1_000 },
        { id: 'u1', role: 'user', text: 'User barrier', timestampMs: 2_000 },
        { id: 'a2', role: 'assistant', text: 'After user', timestampMs: 3_000 },
        { id: 's1', role: 'system', text: 'Context cleared', messageCategory: 'compaction', timestampMs: 4_000 },
        { id: 'a3', role: 'assistant', text: 'After compaction', timestampMs: 5_000 },
        {
          id: 'm1',
          role: 'assistant',
          text: 'Mail task',
          agentFromName: 'Reviewer',
          agentSender: mailSender,
          messageCategory: 'agent-mail',
          timestampMs: 6_000
        },
        { id: 'a4', role: 'assistant', text: 'After mail', timestampMs: 7_000 },
        { id: 'a5', role: 'assistant', text: 'Named peer', agentFromName: 'PeerBot', timestampMs: 8_000 },
        { id: 'a6', role: 'assistant', text: 'Subagent', subagentOwner: 'worker-1', timestampMs: 9_000 },
        { id: 'a7', role: 'assistant', text: 'Back to bot', timestampMs: 10_000 },
        { id: 'a8', role: 'assistant', text: 'First unread', timestampMs: 11_000 },
        { id: 'a9', role: 'assistant', text: 'Same sender after unread', timestampMs: 12_000 },
        { id: 'a10', role: 'assistant', text: 'After 6m gap', timestampMs: 12_000 + 6 * 60 * 1000 }
      ];

      const entries = buildCollapsedChatTimeline(rows, {
        isBotSession: true,
        isSessionWorking: false,
        expandedTurnKeys: new Set<string>(),
        alwaysShowFullMessages: true,
        firstUnreadRowId: 'a8',
        groupTimeGapMs: 5 * 60 * 1000
      });

      const byKey = new Map<string, ChatTimelineEntry>();
      for (let i = 0; i < entries.length; i++) {
        byKey.set(entries[i].entryKey, entries[i]);
      }

      const mustResetIds: string[] = ['a1', 'a2', 'a3', 'a4', 'a5', 'a6', 'a7', 'a8', 'a10'];
      for (let i = 0; i < mustResetIds.length; i++) {
        const entry = byKey.get(mustResetIds[i]);
        expect(entry !== undefined).assertTrue();
        expect(entry!.showSenderHeader).assertTrue();
        expect(entry!.isContinuation).assertFalse();
      }
      const continued = byKey.get('a9');
      expect(continued !== undefined).assertTrue();
      expect(continued!.showSenderHeader).assertFalse();
      expect(continued!.isContinuation).assertTrue();
    });

    it('timelineEntryEquals_detects_showSenderHeader_and_isContinuation_changes', 0, () => {
      const row: ChatRow = { id: 'a1', role: 'assistant', text: 'Hello' };
      const base: ChatTimelineEntry = {
        kind: 'row',
        entryKey: 'a1',
        turnKey: 'u1',
        row: row,
        hideInlineWorkParts: false,
        suppressInlineWorkSummary: false,
        expanded: false,
        durationMs: 0,
        toolCount: 0,
        intermediateStepCount: 0,
        isFirstUnread: false,
        showSenderHeader: true,
        isContinuation: false
      };
      const sameHeader: ChatTimelineEntry = {
        kind: base.kind,
        entryKey: base.entryKey,
        turnKey: base.turnKey,
        row: base.row,
        hideInlineWorkParts: base.hideInlineWorkParts,
        suppressInlineWorkSummary: base.suppressInlineWorkSummary,
        expanded: base.expanded,
        durationMs: base.durationMs,
        toolCount: base.toolCount,
        intermediateStepCount: base.intermediateStepCount,
        isFirstUnread: base.isFirstUnread,
        showSenderHeader: true,
        isContinuation: false
      };
      const flippedHeader: ChatTimelineEntry = {
        kind: base.kind,
        entryKey: base.entryKey,
        turnKey: base.turnKey,
        row: base.row,
        hideInlineWorkParts: base.hideInlineWorkParts,
        suppressInlineWorkSummary: base.suppressInlineWorkSummary,
        expanded: base.expanded,
        durationMs: base.durationMs,
        toolCount: base.toolCount,
        intermediateStepCount: base.intermediateStepCount,
        isFirstUnread: base.isFirstUnread,
        showSenderHeader: false,
        isContinuation: false
      };
      const flippedContinuation: ChatTimelineEntry = {
        kind: base.kind,
        entryKey: base.entryKey,
        turnKey: base.turnKey,
        row: base.row,
        hideInlineWorkParts: base.hideInlineWorkParts,
        suppressInlineWorkSummary: base.suppressInlineWorkSummary,
        expanded: base.expanded,
        durationMs: base.durationMs,
        toolCount: base.toolCount,
        intermediateStepCount: base.intermediateStepCount,
        isFirstUnread: base.isFirstUnread,
        showSenderHeader: true,
        isContinuation: true
      };
      const rowEq = (a: ChatRow, b: ChatRow): boolean => a.id === b.id && a.text === b.text;

      expect(timelineEntryEquals(base, sameHeader, rowEq)).assertTrue();
      expect(timelineEntryEquals(base, flippedHeader, rowEq)).assertFalse();
      expect(timelineEntryEquals(base, flippedContinuation, rowEq)).assertFalse();
    });
  });
}
