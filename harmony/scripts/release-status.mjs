import { execFileSync } from 'node:child_process'
import {
  buildWarecastGhEnv,
  ROOT_DIR,
  readAppManifest,
  loadAgcConfig
} from './deveco-toolchain.mjs'
import { fetchAuthHeaders } from './agc-auth.mjs'
import { listTestVersions } from './agc-test-versions.mjs'

export function git(...args) {
  return execFileSync('git', args, {
    cwd: ROOT_DIR,
    encoding: 'utf8',
    maxBuffer: 8 * 1024 * 1024
  }).trim()
}
export function snapshot() {
  const { versionName, versionCode } = readAppManifest()
  const query = `query($cursor:String,$tag:String!){
repository(owner:"warecast",name:"next-orca-harmony"){
main:ref(qualifiedName:"refs/heads/main"){target{oid}}
tag:ref(qualifiedName:$tag){target{oid ... on Tag{target{oid}}}}
releases(first:5,orderBy:{field:CREATED_AT,direction:DESC}){nodes{tagName isDraft publishedAt}}
issues(first:100,states:OPEN,after:$cursor,orderBy:{field:CREATED_AT,direction:ASC}){nodes{number title updatedAt comments{totalCount}} pageInfo{endCursor hasNextPage}}
}}`
  let cursor
  const issues = []
  let repo
  do {
    const args = ['api', 'graphql', '-f', `query=${query}`, '-f', `tag=refs/tags/v${versionName}`]
    if (cursor) {
      args.push('-f', `cursor=${cursor}`)
    }
    const result = JSON.parse(
      execFileSync('gh', args, { encoding: 'utf8', env: buildWarecastGhEnv(), timeout: 30000 })
    )
    if (result.errors) {
      throw new Error('Incomplete GitHub response')
    }
    repo = result.data.repository
    for (const issue of repo.issues.nodes) {
      issues.push({ ...issue, comments: issue.comments.totalCount })
    }
    const page = repo.issues.pageInfo
    if (page.hasNextPage && !page.endCursor) {
      throw new Error('Missing issue cursor')
    }
    cursor = page.hasNextPage ? page.endCursor : null
  } while (cursor)
  return {
    branch: git('branch', '--show-current'),
    head: git('rev-parse', 'HEAD'),
    dirty: !!git('status', '--porcelain'),
    main: repo.main.target.oid,
    tag: repo.tag?.target.target?.oid ?? repo.tag?.target.oid ?? null,
    versionName,
    versionCode,
    releases: repo.releases.nodes,
    issues
  }
}
export async function versions() {
  const cfg = loadAgcConfig()
  const headers = await fetchAuthHeaders(cfg)
  const rows = []
  for (let page = 1; ; page++) {
    const batch = await listTestVersions(cfg, headers, 50, page)
    if (page > 100 || batch.some((v) => rows.some((old) => old.versionId === v.versionId))) {
      throw new Error('Unstable AppTest pagination')
    }
    rows.push(...batch)
    if (batch.length < 50) {
      break
    }
  }
  return rows.filter((v) => v.releaseType === 6 && v.testType === 3)
}
