#!/usr/bin/env node
// Check or update every pinned dependency, with checksums, in one place.
//
//   node ci/bump-versions.mjs                 # report only (default)
//   node ci/bump-versions.mjs --write         # rewrite pins in place
//   node ci/bump-versions.mjs --only uv,hermes   # limit to some components
//   node ci/bump-versions.mjs --min-age-days 7
//   node ci/bump-versions.mjs --fail-on-updates   # exit 2 when updates exist
//
// Components: uv rtk phonedriver bw gh tea whispercpp parakeet-model hermes
// base-image ci-tools actions
// Releases newer than --min-age-days (default 14) are skipped as a basic
// supply-chain precaution. Nothing is built or tested here: after --write,
// rebuild and run both smoke suites (ci/build.sh, ci/test.sh) before merging.
//
// Set LUCOA_GITHUB_API_TOKEN to avoid GitHub's anonymous rate limit. GITHUB_TOKEN
// is deliberately ignored: on Forgejo it is a Forgejo credential.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync, appendFileSync, readdirSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const option = (name, fallback) => {
  const i = args.indexOf(name);
  return i >= 0 && args[i + 1] ? args[i + 1] : fallback;
};
const write = flag('--write');
const minAgeDays = Number(option('--min-age-days', '14'));
const only = option('--only', '').split(',').filter(Boolean);
const cutoff = Date.now() - minAgeDays * 86_400_000;
const userAgent = 'lucoa-bump-versions';

// ---------- helpers ----------
async function http(url, { headers = {}, method = 'GET' } = {}) {
  const response = await fetch(url, { method, headers: { 'user-agent': userAgent, ...headers } });
  if (!response.ok) throw new Error(`${method} ${url}: HTTP ${response.status}`);
  return response;
}
const json = async (url, headers) => (await http(url, { headers })).json();
function github(path) {
  const headers = { accept: 'application/vnd.github+json' };
  if (process.env.LUCOA_GITHUB_API_TOKEN) headers.authorization = `Bearer ${process.env.LUCOA_GITHUB_API_TOKEN}`;
  return json(`https://api.github.com/${path}`, headers);
}
const old = (date) => Date.parse(date) <= cutoff;

// Highest-versioned stable GitHub release at least minAgeDays old.
async function githubRelease(repo, tagPattern = /^v?\d+\.\d+\.\d+$/) {
  const releases = await github(`repos/${repo}/releases?per_page=100`);
  const release = releases
    .filter((r) => !r.draft && !r.prerelease && tagPattern.test(r.tag_name) && old(r.published_at))
    .sort((a, b) => compareSemver(a.tag_name, b.tag_name))
    .at(-1);
  if (!release) throw new Error(`${repo}: no stable release older than ${minAgeDays} days`);
  return release;
}
function assetDigest(release, name) {
  const asset = release.assets.find((a) => a.name === name);
  if (!asset?.digest?.startsWith('sha256:')) throw new Error(`${release.tag_name}: no sha256 digest for ${name}`);
  return asset.digest.slice('sha256:'.length);
}
function lsRemoteTag(url, tag) {
  const out = execFileSync('git', ['ls-remote', url, `refs/tags/${tag}`, `refs/tags/${tag}^{}`], { encoding: 'utf8' });
  const lines = out.trim().split('\n').filter(Boolean).map((l) => l.split('\t'));
  const peeled = lines.find(([, ref]) => ref.endsWith('^{}')) ?? lines[0];
  if (!peeled) throw new Error(`${url}: tag ${tag} not found`);
  return peeled[0];
}

class EnvFile {
  constructor(path) { this.path = join(root, path); this.text = readFileSync(this.path, 'utf8'); }
  get(key) {
    const m = this.text.match(new RegExp(`^${key}=(.*)$`, 'm'));
    if (!m) throw new Error(`${this.path}: missing ${key}`);
    return m[1];
  }
  set(key, value) { this.text = this.text.replace(new RegExp(`^${key}=.*$`, 'm'), `${key}=${value}`); }
  save() { writeFileSync(this.path, this.text); }
}

const results = [];
const pendingWrites = [];
function record(component, current, latest, apply) {
  // Never downgrade: a pin may be newer than the age cutoff allows.
  const semver = /\d+\.\d+\.\d+/;
  const changed = semver.test(current) && semver.test(latest)
    ? compareSemver(latest, current) > 0
    : current !== latest;
  if (!changed) latest = current;
  results.push({ component, current, latest, changed });
  // Apply callbacks may be async.
  if (changed && write) pendingWrites.push(Promise.resolve(apply()));
}

// ---------- components ----------
const versions = new EnvFile('build/versions.env');
const tools = new EnvFile('ci/tools.env');

const components = {
  async uv() {
    const release = await githubRelease('astral-sh/uv');
    const version = release.tag_name;
    record('uv', versions.get('UV_VERSION'), version, () => {
      versions.set('UV_VERSION', version);
      versions.set('UV_X64_SHA256', assetDigest(release, 'uv-x86_64-unknown-linux-gnu.tar.gz'));
      versions.set('UV_ARM64_SHA256', assetDigest(release, 'uv-aarch64-unknown-linux-gnu.tar.gz'));
    });
  },

  async rtk() {
    const release = await githubRelease('rtk-ai/rtk');
    const version = release.tag_name.replace(/^v/, '');
    record('rtk', versions.get('RTK_VERSION'), version, () => {
      versions.set('RTK_VERSION', version);
      versions.set('RTK_X64_SHA256', assetDigest(release, 'rtk-x86_64-unknown-linux-musl.tar.gz'));
      versions.set('RTK_ARM64_SHA256', assetDigest(release, 'rtk-aarch64-unknown-linux-musl.tar.gz'));
    });
  },

  async phonedriver() {
    const release = await githubRelease('hridaya423/phonedriver');
    const version = release.tag_name.replace(/^v/, '');
    record('phonedriver', versions.get('PHONEDRIVER_VERSION'), version, () => {
      versions.set('PHONEDRIVER_VERSION', version);
      versions.set('PHONEDRIVER_X64_SHA256', assetDigest(release, 'phonedriver-x86_64-unknown-linux-gnu.tar.gz'));
      versions.set('PHONEDRIVER_ARM64_SHA256', assetDigest(release, 'phonedriver-aarch64-unknown-linux-gnu.tar.gz'));
    });
  },

  // Bitwarden CLI: the npm package @bitwarden/cli, run on Hermes's Node.
  // build/bw/package.json pins it and package-lock.json is regenerated with
  // npm's --before at the age cutoff, so its dependencies follow the same age
  // rule. LICENSE_GPL.txt at the cli-v tag has no release digest.
  async bw() {
    const packument = await json('https://registry.npmjs.org/@bitwarden%2fcli');
    const version = Object.keys(packument.versions)
      .filter((v) => /^\d+\.\d+\.\d+$/.test(v) && !packument.versions[v].deprecated && old(packument.time[v]))
      .sort(compareSemver).at(-1);
    if (!version) throw new Error(`@bitwarden/cli: no stable version older than ${minAgeDays} days`);
    record('bw', versions.get('BW_VERSION'), version, async () => {
      const license = await (await http(`https://raw.githubusercontent.com/bitwarden/clients/cli-v${version}/LICENSE_GPL.txt`)).arrayBuffer();
      const dir = join(root, 'build/bw');
      const files = ['package.json', 'package-lock.json'].map((name) => join(dir, name));
      const saved = files.map((file) => readFileSync(file, 'utf8'));
      try {
        const pkg = JSON.parse(saved[0]);
        pkg.dependencies['@bitwarden/cli'] = version;
        writeFileSync(files[0], `${JSON.stringify(pkg, null, 2)}\n`);
        execFileSync('npm', ['install', '--package-lock-only', '--ignore-scripts', '--no-audit', '--no-fund',
          `--before=${new Date(cutoff).toISOString()}`], { cwd: dir, stdio: ['ignore', 'ignore', 'inherit'] });
      } catch (error) {
        files.forEach((file, n) => writeFileSync(file, saved[n]));
        throw new Error(`bw: regenerating build/bw/package-lock.json failed: ${error.message}`);
      }
      versions.set('BW_VERSION', version);
      versions.set('BW_LICENSE_SHA256', createHash('sha256').update(Buffer.from(license)).digest('hex'));
    });
  },

  async gh() {
    const release = await githubRelease('cli/cli');
    const version = release.tag_name.replace(/^v/, '');
    record('gh', versions.get('GH_VERSION'), version, () => {
      versions.set('GH_VERSION', version);
      versions.set('GH_X64_SHA256', assetDigest(release, `gh_${version}_linux_amd64.tar.gz`));
      versions.set('GH_ARM64_SHA256', assetDigest(release, `gh_${version}_linux_arm64.tar.gz`));
    });
  },

  // tea is released on gitea.com, whose API gives no asset digests: the
  // checksums are dl.gitea.com's .sha256 files, the license is hashed here.
  async tea() {
    const releases = await json('https://gitea.com/api/v1/repos/gitea/tea/releases?limit=50');
    const release = releases
      .filter((r) => !r.draft && !r.prerelease && /^v\d+\.\d+\.\d+$/.test(r.tag_name) && old(r.published_at))
      .sort((a, b) => compareSemver(a.tag_name, b.tag_name))
      .at(-1);
    if (!release) throw new Error(`gitea/tea: no stable release older than ${minAgeDays} days`);
    const version = release.tag_name.replace(/^v/, '');
    record('tea', versions.get('TEA_VERSION'), version, async () => {
      const sha = async (arch) => {
        const text = await (await http(`https://dl.gitea.com/tea/${version}/tea-${version}-linux-${arch}.sha256`)).text();
        const digest = text.trim().split(/\s+/)[0];
        if (!/^[0-9a-f]{64}$/.test(digest)) throw new Error(`tea ${version}: bad checksum file for ${arch}`);
        return digest;
      };
      versions.set('TEA_VERSION', version);
      versions.set('TEA_X64_SHA256', await sha('amd64'));
      versions.set('TEA_ARM64_SHA256', await sha('arm64'));
      const license = await (await http(`https://gitea.com/gitea/tea/raw/tag/${release.tag_name}/LICENSE`)).arrayBuffer();
      versions.set('TEA_LICENSE_SHA256', createHash('sha256').update(Buffer.from(license)).digest('hex'));
    });
  },

  // whisper.cpp: only parakeet-cli is built, from the tag's source archive,
  // which has no release digest: the archive is hashed here.
  async whispercpp() {
    const release = await githubRelease('ggml-org/whisper.cpp');
    const version = release.tag_name.replace(/^v/, '');
    record('whisper.cpp', versions.get('WHISPERCPP_VERSION'), version, async () => {
      const url = `https://github.com/ggml-org/whisper.cpp/archive/refs/tags/${release.tag_name}.tar.gz`;
      const archive = await (await http(url)).arrayBuffer();
      versions.set('WHISPERCPP_VERSION', version);
      versions.set('WHISPERCPP_SHA256', createHash('sha256').update(Buffer.from(archive)).digest('hex'));
    });
  },

  // Parakeet's model, which lucoa-stt downloads on first use: the newest commit
  // of its Hugging Face repository that passes the age rule, and the file's
  // SHA-256 from Hugging Face's LFS metadata. Commits that leave the file as it
  // is (a README edit) are not taken.
  async 'parakeet-model'() {
    const repo = versions.get('PARAKEET_MODEL_REPO');
    const file = versions.get('PARAKEET_MODEL_FILE');
    const commits = await json(`https://huggingface.co/api/models/${repo}/commits/main`);
    const commit = commits.find((c) => old(c.date));
    if (!commit) throw new Error(`${repo}: no commit older than ${minAgeDays} days`);
    const tree = await json(`https://huggingface.co/api/models/${repo}/tree/${commit.id}`);
    const sha256 = tree.find((entry) => entry.path === file)?.lfs?.oid ?? '';
    if (!/^[0-9a-f]{64}$/.test(sha256)) throw new Error(`${repo}@${commit.id}: no sha256 for ${file}`);
    record('parakeet-model', versions.get('PARAKEET_MODEL_SHA256').slice(0, 12), sha256.slice(0, 12), () => {
      versions.set('PARAKEET_MODEL_COMMIT', commit.id);
      versions.set('PARAKEET_MODEL_SHA256', sha256);
    });
  },

  // Hermes Agent: the release tag and its commit (build/fetch-hermes.sh checks
  // that the tag names the commit).
  async hermes() {
    const release = await githubRelease('NousResearch/hermes-agent', /^v\d{1,3}\.\d+\.\d+$/);
    const version = release.tag_name.slice(1);
    record('hermes-agent', versions.get('HERMES_VERSION'), version, async () => {
      const commit = lsRemoteTag('https://github.com/NousResearch/hermes-agent', release.tag_name);
      versions.set('HERMES_VERSION', version);
      versions.set('HERMES_COMMIT', commit);
    });
  },

  async 'base-image'() {
    const dockerfile = join(root, 'Dockerfile');
    let text = readFileSync(dockerfile, 'utf8');
    const m = text.match(/^FROM docker\.io\/library\/debian:(trixie-slim)@(sha256:[0-9a-f]{64})/m);
    if (!m) throw new Error('Dockerfile: digest-pinned debian:trixie-slim FROM line not found');
    const { token } = await json('https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/debian:pull');
    const response = await http(`https://registry-1.docker.io/v2/library/debian/manifests/${m[1]}`, {
      method: 'HEAD',
      headers: {
        authorization: `Bearer ${token}`,
        accept: 'application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json',
      },
    });
    const digest = response.headers.get('docker-content-digest');
    if (!digest?.startsWith('sha256:')) throw new Error('Docker Hub did not return an index digest');
    record(`debian:${m[1]}`, m[2].slice(0, 19), digest.slice(0, 19), () => {
      const today = new Date().toISOString().slice(0, 10);
      text = text.replace(m[2], digest).replace(/(reviewed )\d{4}-\d{2}-\d{2}/, `$1${today}`);
      writeFileSync(dockerfile, text);
    });
  },

  async 'ci-tools'() {
    const specs = [
      ['SHELLCHECK', 'koalaman/shellcheck', (v) => `shellcheck-${v}.linux.x86_64.tar.gz`],
      ['HADOLINT', 'hadolint/hadolint', () => 'hadolint-linux-x86_64'],
      ['TRIVY', 'aquasecurity/trivy', (v) => `trivy_${v.slice(1)}_Linux-64bit.tar.gz`],
      ['COSIGN', 'sigstore/cosign', () => 'cosign-linux-amd64'],
    ];
    for (const [key, repo, asset] of specs) {
      const release = await githubRelease(repo, /^v\d+\.\d+\.\d+$/);
      record(repo.split('/')[1], tools.get(`${key}_VERSION`), release.tag_name, () => {
        tools.set(`${key}_VERSION`, release.tag_name);
        tools.set(`${key}_SHA256`, assetDigest(release, asset(release.tag_name)));
      });
    }
  },

  async actions() {
    const files = ['.github/workflows', '.forgejo/workflows']
      .filter((dir) => existsSync(join(root, dir)))
      .flatMap((dir) => readdirSync(join(root, dir)).filter((f) => /\.ya?ml$/.test(f)).map((f) => join(root, dir, f)));
    const pattern = /uses: (https:\/\/data\.forgejo\.org\/)?actions\/([\w-]+)@([0-9a-f]{40}) # (v[\d.]+)/g;
    const seen = new Map();
    for (const file of files) {
      for (const [, , action, , tag] of readFileSync(file, 'utf8').matchAll(pattern)) seen.set(action, tag);
    }
    for (const [action, current] of seen) {
      const release = await githubRelease(`actions/${action}`, /^v\d+\.\d+\.\d+$/);
      const tag = release.tag_name;
      record(`actions/${action}`, current, tag, () => {
        const sha = lsRemoteTag(`https://github.com/actions/${action}`, tag);
        for (const file of files) {
          let text = readFileSync(file, 'utf8');
          const forgejoMirror = text.includes(`data.forgejo.org/actions/${action}@`);
          if (forgejoMirror && lsRemoteTag(`https://data.forgejo.org/actions/${action}`, tag) !== sha) {
            throw new Error(`data.forgejo.org mirror of actions/${action} ${tag} differs from GitHub; not updating`);
          }
          text = text.replace(new RegExp(`(actions/${action}@)[0-9a-f]{40} # v[\\d.]+`, 'g'), `$1${sha} # ${tag}`);
          writeFileSync(file, text);
        }
      });
    }
  },
};

function compareSemver(a, b) {
  const parse = (v) => v.match(/(\d+)\.(\d+)\.(\d+)/).slice(1).map(Number);
  const pa = parse(a);
  const pb = parse(b);
  for (let i = 0; i < 3; i++) if (pa[i] !== pb[i]) return pa[i] - pb[i];
  return 0;
}

// ---------- main ----------
const selected = only.length ? only : Object.keys(components);
for (const name of selected) if (!components[name]) throw new Error(`unknown component: ${name}`);
const errors = [];
for (const name of selected) {
  try {
    await components[name]();
  } catch (error) {
    errors.push(`${name}: ${error.message}`);
  }
}
for (const outcome of await Promise.allSettled(pendingWrites)) {
  if (outcome.status === 'rejected') errors.push(outcome.reason.message);
}
// Never save half-updated pins (for example a version without its checksum).
if (write && !errors.length) { versions.save(); tools.save(); }

const lines = [
  `### Pinned dependencies (${write ? 'updated' : 'check only'}, min age ${minAgeDays} days)`, '',
  '| Component | Current | Available |', '| --- | --- | --- |',
  ...results.map((r) => `| ${r.component} | ${r.current} | ${r.changed ? `**${r.latest}**` : r.latest} |`),
  ...(errors.length ? ['', 'Errors:', ...errors.map((e) => `- ${e}`)] : []),
];
console.log(lines.join('\n'));
const summaryFile = process.env.GITHUB_STEP_SUMMARY;
if (summaryFile) appendFileSync(summaryFile, `${lines.join('\n')}\n`);
const updates = results.filter((r) => r.changed).length;
if (write && updates) console.log('\nRebuild and run ci/test.sh before committing these pins.');
if (errors.length) process.exitCode = 1;
else if (updates && flag('--fail-on-updates')) process.exitCode = 2;
