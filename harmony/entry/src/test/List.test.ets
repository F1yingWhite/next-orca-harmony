import botListReaderTest from './BotListReader.test';
import localUnitTest from './LocalUnit.test';

export default function testsuite() {
  localUnitTest();
  botListReaderTest();
}