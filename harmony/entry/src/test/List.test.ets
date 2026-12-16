import botListReaderTest from './BotListReader.test';
import localUnitTest from './LocalUnit.test';
import tailscaleControlServerTest from './TailscaleControlServer.test';

export default function testsuite() {
  localUnitTest();
  botListReaderTest();
  tailscaleControlServerTest();
}