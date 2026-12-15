import { describe, expect, it } from '@ohos/hypium';
import { fetchBotsListDeduped } from '../main/ets/application/bot-list-reader';
import { RpcResponse } from '../main/ets/protocol/reply-readers';
import { DirectTransport } from '../main/ets/transport/direct-transport';

class VersionedBotTransport extends DirectTransport {
  version: number = 0;

  async request(_method: string): Promise<RpcResponse> {
    const reply = new RpcResponse();
    reply.ok = true;
    const data: Record<string, Object> = { 'version': ++this.version };
    reply.result = data;
    return reply;
  }
}

export default function botListReaderTest(): void {
  describe('Bot list freshness', () => {
    it('shares a fresh read after a write even when an earlier read is pending', 0, async () => {
      const transport = new VersionedBotTransport();
      const before = fetchBotsListDeduped(transport);
      const after = fetchBotsListDeduped(transport, true);
      const concurrent = fetchBotsListDeduped(transport, true);
      const observer = fetchBotsListDeduped(transport);
      expect((await before)['version']).assertEqual(1);
      expect((await after)['version']).assertEqual(2);
      expect((await concurrent)['version']).assertEqual(2);
      expect((await observer)['version']).assertEqual(2);
    });
  });
}
