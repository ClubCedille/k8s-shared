const fs = require('fs')
const path = require('path')
const { execFileSync } = require('child_process')

async function main() {
  const endpoint = process.env.OMNI_ENDPOINT
  const serviceAccountKey = process.env.OMNI_SERVICE_ACCOUNT_KEY
  if (!endpoint || !serviceAccountKey) {
    throw new Error('OMNI_ENDPOINT and OMNI_SERVICE_ACCOUNT_KEY must be set in the environment')
  }

  const runnerTemp = process.env.RUNNER_TEMP
  if (!runnerTemp) {
    throw new Error('RUNNER_TEMP is not set')
  }

  const omnictl = path.join(runnerTemp, 'omnictl')
  const kubeconfig = path.join(runnerTemp, 'kubeconfig')
  fs.rmSync(omnictl, { force: true })
  fs.rmSync(kubeconfig, { force: true })

  const downloadUrl = `${endpoint.replace(/\/+$/, '')}/api/omnictl/omnictl-linux-amd64`
  const response = await fetch(downloadUrl)
  if (!response.ok) {
    throw new Error(`Failed to download omnictl from ${downloadUrl}: ${response.status} ${response.statusText}`)
  }
  fs.writeFileSync(omnictl, Buffer.from(await response.arrayBuffer()), { mode: 0o700 })
  fs.chmodSync(omnictl, 0o700)

  const cluster = process.env.INPUT_CLUSTER || 'k8s-shared'
  const user = process.env.INPUT_USER || 'tofu-ci'
  const ttl = process.env.INPUT_TTL || '1h'

  execFileSync(
    omnictl,
    [
      'kubeconfig',
      '--cluster',
      cluster,
      '--service-account',
      '--user',
      user,
      '--ttl',
      ttl,
      '--force',
      kubeconfig,
    ],
    { env: process.env, stdio: 'inherit' },
  )
  fs.chmodSync(kubeconfig, 0o600)

  const githubEnv = process.env.GITHUB_ENV
  if (!githubEnv) {
    throw new Error('GITHUB_ENV is not set')
  }
  fs.appendFileSync(githubEnv, `KUBE_CONFIG_PATH=${kubeconfig}\nKUBECONFIG=${kubeconfig}\n`)

  console.log(`Generated kubeconfig for cluster ${cluster} at ${kubeconfig}`)
}

main().catch(error => {
  console.error(error.message)
  process.exitCode = 1
})
