import { appTasks } from '@ohos/hvigor-ohos-plugin'

import { execFileSync } from 'node:child_process'
import { resolve } from 'node:path'

execFileSync(
  process.execPath,
  [
    resolve(
      __dirname,
      process.env.ORCA_DEBUG_ADAPTER === '1'
        ? 'scripts/adapter-cache.mjs'
        : 'mobile-adapter/generate.mjs'
    )
  ],
  {
    stdio: 'inherit'
  }
)

export default {
  system: appTasks /* Built-in plugin of Hvigor. It cannot be modified. */,
  plugins: [] /* Custom plugin to extend the functionality of Hvigor. */
}
