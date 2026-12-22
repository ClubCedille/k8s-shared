const fs = require('fs')
const path = require('path')

const runnerTemp = process.env.RUNNER_TEMP
if (runnerTemp) {
  for (const name of ['kubeconfig', 'omnictl']) {
    try {
      fs.rmSync(path.join(runnerTemp, name), { force: true })
    } catch (error) {
      console.warn(`Failed to remove ${name}: ${error.message}`)
    }
  }
}
