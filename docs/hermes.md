# Hermes Agent

lucoa's main agent is [Hermes Agent](https://github.com/NousResearch/hermes-agent)
(MIT), pinned in [`build/versions.env`](../build/versions.env) by release,
commit, and installer checksum. The default workload, run by
`scripts/supervise.sh` as `lutvzn` with `/workspace` as its working directory,
is:

| Process | What it does | Port |
| --- | --- | --- |
| `hermes dashboard --host 0.0.0.0 --port 8787` | Web UI: chat, sessions, models and keys, config, cron, skills, plugins, messaging channels, logs | 8787 (plain HTTP) |
| `hermes gateway run` | Runs scheduled (cron) jobs and the messaging platforms you connect (Telegram, Discord, Slack, ...) | none (outbound only) |

If either process exits by itself, the other is stopped and the container exits
with status 1, so the engine's restart policy restarts it. `SIGTERM`
(`podman stop`) stops both and exits 0. Hermes's OpenAI-compatible API server
is off.

## Dashboard sign-in

The dashboard listens on a non-loopback address, where Hermes refuses to start
without an auth provider. On every start, `scripts/dashboard-auth.sh` checks
that one is configured. Your own sign-in always wins. It counts as configured when one of these is set:

- `HERMES_DASHBOARD_BASIC_AUTH_PASSWORD` or `..._PASSWORD_HASH`, in the container environment or in `~/.hermes/.env`;
- `HERMES_DASHBOARD_OAUTH_CLIENT_ID` or `HERMES_DASHBOARD_SESSION_TOKEN`;
- a `password` or `password_hash` under `dashboard.basic_auth` in `~/.hermes/config.yaml`
  (what `hermes dashboard password` writes).

If none is set, lucoa uses its own generated sign-in, created on first start:

- A random password for the user `lutvzn`, written to
  `~/.local/state/lucoa/dashboard-password` (mode `0600`) in the home volume.
- Its scrypt hash and a session-signing secret, in
  `~/.local/state/lucoa/dashboard-auth.env` (mode `0600`). `scripts/supervise.sh`
  hands them to the dashboard process only, as `HERMES_DASHBOARD_BASIC_AUTH_*`
  variables. They stay out of `config.yaml`, because the signed-in dashboard
  sends `config.yaml` to the browser (its config page and `/api/config`).
- The log names the password file. It never prints the password.

```sh
podman exec lucoa cat /home/lutvzn/.local/state/lucoa/dashboard-password
```

For a new random password, delete both files and restart:

```sh
podman exec lucoa rm /home/lutvzn/.local/state/lucoa/dashboard-password \
  /home/lutvzn/.local/state/lucoa/dashboard-auth.env
podman restart lucoa
```

To choose your own password, run `hermes dashboard password` and restart. From
then on lucoa's generated sign-in is not used; the two files above stay, but
you can delete them.

```sh
podman exec -it lucoa hermes dashboard password   # prompts for the new password
podman restart lucoa
```

`hermes dashboard password` stores the hash and a signing secret in
`config.yaml`, so the signed-in dashboard shows them on its config page. Only
someone already signed in sees them, but if you would rather keep them out of
the browser, supply the sign-in through the environment instead.

You can also set the sign-in through the environment (see
[`.env.example`](../.env.example)). It overrides `config.yaml`, and lucoa then
creates no sign-in of its own:

- `HERMES_DASHBOARD_BASIC_AUTH_USERNAME`
- `HERMES_DASHBOARD_BASIC_AUTH_PASSWORD`, or `..._PASSWORD_HASH` for an scrypt hash
- `HERMES_DASHBOARD_BASIC_AUTH_SECRET`: 32 or more random bytes, so sign-ins survive restarts

Sessions last 12 hours by default (`dashboard.basic_auth.session_ttl_seconds`).

**The password gives full control of Hermes**, which runs any command as
`lutvzn` in the container and can reach everything the container can reach on
the network. Sign-in attempts are refused with 401. `/api/status` is public by
Hermes's design: it shows the version and whether the gateway runs, but no
configuration or sessions.

### Behind a reverse proxy

The dashboard checks the `Host` and `Origin` of requests. Behind an HTTPS
reverse proxy (for example Traefik), set the public URL so it is trusted:

```sh
HERMES_DASHBOARD_PUBLIC_URL=https://hermes.example.com
```

Put it in the environment file and recreate the container. The proxy should
pass WebSockets (the chat uses them). The container itself always serves plain
HTTP on 8787.

Use the environment variable, not `dashboard.public_url` in `config.yaml`.
lucoa passes the variable to the dashboard only. Hermes 0.23.4 also applies
the setting to the gateway's private 127.0.0.1 listener, which then requires a
sign-in it does not have and exits. `config.yaml` reaches both processes, so it
would stop the gateway.

## Models and providers

Add a model provider in the dashboard's model and API-key pages, or run
`podman exec -it lucoa hermes setup` (or `hermes model`). Keys are stored in
`~/.hermes/.env` and OAuth sign-ins in `~/.hermes`, both in the home volume.
Keys can also come from the container environment (`--env-file`).

## Terminal use

`podman exec -it lucoa hermes` opens Hermes's terminal UI. It uses the same
sessions, memory, and skills as the dashboard. Other useful commands:
`hermes doctor`, `hermes sessions list`, `hermes cron list`, `hermes gateway
status`, `hermes config`. Command overrides, such as `podman run ... lucoa
hermes`, also work: the entrypoint links the Hermes runtime into the home
first (see below).

## Messaging and cron

The gateway is always running. Connect platforms in the dashboard's channels
page or with `podman exec -it lucoa hermes gateway setup`, then restart the
container so the gateway loads them. Scheduled jobs (`hermes cron`, or the
dashboard's cron page) run in the gateway. The gateway opens no inbound port;
platforms that need a webhook are not set up here.

## Hermes home and runtime

`HERMES_HOME=/home/lutvzn/.hermes`, in the home volume, holds your data:

- `config.yaml` and `.env`
- sessions (`state.db`) and memories
- skills, cron jobs, plugins, and logs

The Hermes install is in the image, in `/opt/hermes`, built the way Hermes's
official image builds it (see [build and CI](build-and-ci.md#hermes-build)):

- the source at the pinned commit, without `.git`, tests, the docs site or the
  desktop app; `install-stamp.json` records the commit and version
- `.venv/`: a sealed Python environment with the extras `all`, `messaging`,
  `anthropic` and `documents`
- `ui-tui/` and `hermes_cli/web_dist/`: the built terminal UI and dashboard
  (their build dependencies are not in the image)
- `tools/`: Hermes's own Python 3.14, Node.js and npm, FFmpeg, ripgrep and uv,
  from its pinned `pm/lock.json`; `HERMES_RUNTIME_DIR` names it

The image sets `MALLOC_ARENA_MAX=2`, which limits glibc's memory arenas. In a
test with an empty home it lowered each Hermes process's memory by about 4%;
override it with `-e MALLOC_ARENA_MAX=...` if needed.

Root owns `/opt/hermes` and lutvzn cannot write to it, so a command cannot
change the install or rebind it to another home. `hermes`, `python3`, `node`,
`npm`, `npx`, `ffmpeg`, `ffprobe` and `rg` in `/usr/local/bin` are links into
it, as in the official image.

A `sitecustomize.py` in Hermes's environment (`build/hermes-sitecustomize.py`)
stops Hermes's file copies from carrying the `security.selinux` attribute.
Under rootless Podman on an SELinux host, the image's files carry the running
container's private label. Without this, the bundled skills Hermes copies into
`~/.hermes/skills` keep that label, and the next container (or a backup
container) cannot read them.

Extras outside the sealed set (another messaging platform, a tool's Python
package) are installed by Hermes when first used, into `~/.hermes`, so they
stay with the home volume. Matrix is one: on its first start Hermes installs the
`matrix` extra into `~/.hermes/installs/` and logs that Matrix needs a restart.
Matrix connects after the next restart.

### Moving from the official image

The official image keeps the Hermes home at `/opt/data`, and the data in it
refers to that path: hook commands, scripts, cron jobs, skills and memories.
In this image `/opt/data` is a link to `/home/lutvzn/.hermes`, so those paths
keep working after the data is copied over. To move:

1. Stop the old container, and remove or move its unit so it doesn't start
   again. Two gateways on the same Matrix or email account both answer.
2. Copy its data directory into `~/.hermes` in lucoa's home volume. Leave out
   `.cache`, `tmp`, `home/` (the old `$HOME`: copy what you need from it into
   lucoa's home instead), sockets, pid files and locks, and also
   `installs/`. The official image's `installs/` holds a dependency
   environment of its own. Copied here, it makes Hermes report the
   install out of sync; Hermes reinstalls the extras it needs instead.
3. If the old setup ran the API server and you do not want it here, comment
   out the `API_SERVER_*` lines in `~/.hermes/.env`. The gateway starts the API
   server whenever `API_SERVER_KEY` is set.
4. Start lucoa and restart it once more after Hermes has installed the extras it
   needs (see above).

## Updates

The checkout carries an install-method marker (`docker`), so `hermes update`
and the dashboard's update button do not try to update Hermes in place. Update
by rebuilding the image with a new pin: `node ci/bump-versions.mjs --only
hermes --write`, then build, test, and recreate the container. Your data stays
in the home volume. Read the release notes first: Hermes migrates
`config.yaml` and `state.db` forward on start, and an older image may not read
them afterwards. Back up the home volume before upgrading
([operations](operations.md#backups)).

## No browser

The image has no Chromium (dropped on 2026-11-24, which saves about 0.7 GB), so
Hermes's browser tools are unavailable. Its web search and page-fetch tools do
not need a browser. To use the browser tools, point `browser.cdp_url` in
`config.yaml` at a Chromium you run elsewhere, or use a cloud browser provider
that Hermes supports (such as Browserbase).

## The rtk plugin

[rtk](https://github.com/rtk-ai/rtk) condenses command output to save tokens.
The image includes rtk's own Hermes plugin, `rtk-rewrite`, generated at build
time by `rtk init --agent hermes`. The plugin is a `pre_tool_call` hook: it
passes each `terminal` tool command through `rtk rewrite`, for example
`git status` → `rtk git status`. If rtk fails, the command runs unchanged.

On each start, `scripts/seed-plugins.sh` copies the plugin to
`~/.hermes/plugins/rtk-rewrite` if it is missing. A newer image's copy replaces
it only while it is unedited. If you delete it, it is not copied back (delete
`~/.local/state/lucoa/rtk-rewrite.sha256` to get it back). The image never
enables it; Hermes plugins are opt-in:

```sh
podman exec lucoa hermes plugins enable rtk-rewrite
podman restart lucoa
```

`hermes plugins disable rtk-rewrite` turns it off again.

## Phone control (PhoneDriver)

[PhoneDriver](https://phonedriver.dev) (AGPL-3.0) lets Hermes read and operate
an Android phone. It shows the screen as numbered text lines, and Hermes taps,
types, scrolls and launches apps by those numbers. The image includes
`phonedriver` 0.1.7 (pinned by checksum, licenses in
`/opt/lucoa/share/phonedriver`) and Debian's `adb`. Nothing is installed on the
phone: PhoneDriver pushes a small helper over adb each time it connects.

- **Android 8.0 or later only.** PhoneDriver drives iPhones only from a Mac or
  Windows, so not from lucoa.
- **How it runs.** Hermes starts `phonedriver mcp` as a stdio MCP server. That
  server starts the PhoneDriver daemon (socket
  `$XDG_RUNTIME_DIR/phonedriver/daemon.sock`, mode 600), and the daemon starts
  adb's server on `127.0.0.1:5037` inside the container the first time it needs
  one. Nothing listens beyond loopback. The `phonedriver` command line uses the
  same daemon from Hermes's terminal tool or `podman exec`.
- **State.** adb's key (`~/.android/adbkey`, which the phone remembers once you
  allow it) and PhoneDriver's files (`~/.phonedriver`) are in the home volume.
- **Skill.** `seed-plugins.sh` places PhoneDriver's own agent instructions
  (`phonedriver skill`) as the Hermes skill `~/.hermes/skills/phonedriver`,
  with the same rules as the rtk plugin. The checksum file is
  `~/.local/state/lucoa/skills-phonedriver.sha256`.
- **Payment guard.** PhoneDriver holds taps on Pay, Buy, Place order and similar
  until a person approves them. It asks through MCP elicitation, and Hermes
  shows that question where you talk to it (the dashboard or a messaging
  platform). It declines if nobody answers within 5 minutes. Leave
  `PHONEDRIVER_GUARD` unset.

### Phone on USB to the host

The phone's USB node must be writable by the host user that runs the rootless
container. udev gives it only to root and to whoever sits at the console. This
is the one host step that needs root:

1. On the host, install the udev rule from the sibling repository
   [`lucoa-host/udev/70-lucoa-adb.rules`](../../lucoa-host/udev/70-lucoa-adb.rules).
   It gives the `lutvzn` group any USB device that has an adb interface:

   ```sh
   sudo install -m 0644 udev/70-lucoa-adb.rules /etc/udev/rules.d/
   sudo udevadm control --reload
   sudo udevadm trigger --subsystem-match=usb --action=change
   ```

2. Bind-mount the USB bus into lucoa. Use the whole directory rather than one
   device, so a replugged phone (which gets a new device number) shows up
   without a restart. On SELinux hosts the container also needs
   `SecurityLabelDisable=true`, or containers allowed to use devices
   (`setsebool -P container_use_devices on`):

   ```ini
   Volume=/dev/bus/usb:/dev/bus/usb
   SecurityLabelDisable=true
   ```

   Compose: `- /dev/bus/usb:/dev/bus/usb` under `volumes` and `label=disable`
   under `security_opt`. No capability, device cgroup rule, or privileged mode
   is needed.

3. On the phone, open Developer options and turn on **USB debugging**. Run
   `podman exec lucoa adb devices`, then tap **Allow** (and "Always allow from
   this computer") on the phone's prompt.

4. Add the MCP server to Hermes once, then restart. `hermes mcp add` asks
   "Enable all 18 tools? [Y/n/select]", and without an answer it saves
   nothing:

   ```sh
   podman exec -it lucoa hermes mcp add phonedriver --command phonedriver --args mcp
   podman exec lucoa hermes mcp test phonedriver
   podman restart lucoa
   ```

   Hermes passes the MCP server only a filtered environment (PATH, HOME, the
   `XDG_*` directories). PhoneDriver settings such as
   `PHONEDRIVER_ALLOW_DEVICES` go in the server's `env:` in
   `~/.hermes/config.yaml` (or `--env KEY=VALUE` on `hermes mcp add`), not in
   the container's environment.

5. Check: `podman exec lucoa phonedriver doctor` and
   `podman exec lucoa phonedriver devices`.

Hermes then has full control of the phone, including an adb shell. Keep the
phone unlocked while it works: PhoneDriver cannot enter a passcode or pass a
fingerprint check, and a locked phone stops the task.

### Phone over Wi-Fi

Android 11 and later can use Wireless debugging instead of the cable. In a
container, `phonedriver pair` cannot find the phone: it needs adb's mDNS and the
same network segment. Pair and connect by address instead, using the pairing
code and ports that Wireless debugging shows on the phone:

```sh
podman exec lucoa adb pair 10.0.0.x:PAIR_PORT PAIRING_CODE
podman exec lucoa adb connect 10.0.0.x:PORT
```

The port changes when Wireless debugging restarts. With the cable connected
once, `phonedriver untether` switches adb on the phone to port 5555 until the
phone reboots. It then listens on every network the phone joins, so use it only
on trusted networks.

## GitHub and Gitea CLIs

The image includes `gh` 2.104.0 (GitHub CLI) and `tea` 0.16.0 (Gitea CLI), both
MIT, pinned by checksum, licenses in `/opt/lucoa/share/gh` and
`/opt/lucoa/share/tea`. `tea` talks to Gitea's API, which Forgejo also serves;
Forgejo-only features are outside it.

Hermes removes `GH_TOKEN` and `GITHUB_TOKEN` from the environment of every
command it runs, so a token in the container environment or `~/.hermes/.env`
does not reach `gh` there. Sign in once instead. Both CLIs store the token as
a plain file in the home volume (there is no keyring in the container):
`~/.config/gh/hosts.yml` and `~/.config/tea/config.yml`.

```sh
podman exec -it lucoa gh auth login
podman exec -it lucoa tea login add --url https://git.example.com --token TOKEN
```

Any command Hermes runs can use those sign-ins, so give them the narrowest
token that does the job (a fine-grained GitHub token for the repositories
Hermes should touch, a Gitea token with limited scopes).

The image sets `GH_TELEMETRY=0`, which turns off gh's usage telemetry (on by
default), and `GH_NO_UPDATE_NOTIFIER=1`, since the image owns the install. Set either differently in the container environment to change it.

## Bitwarden CLI (bw)

The image includes the Bitwarden password manager CLI, `bw` 2026.10.1: the
npm package `@bitwarden/cli`, Bitwarden's open-source build (GPL-3.0, license
in `/opt/lucoa/share/bw`), installed from a lockfile into `/opt/lucoa/lib/bw`
and run on Hermes's Node.js. It works with Bitwarden's servers and with
self-hosted Vaultwarden. Secrets Manager (`bw sm`) is only in the commercial
`bw-bit-*` build, and the separate Secrets Manager CLI, `bws`, is not
installed.

- **Node.js.** bw shares Hermes's Node (26 at the current pin) instead of
  bundling its own (the release binary carries Node 22, about 124 of its
  143 MB). Bitwarden builds and tests the binary on Node 22; the package asks
  for Node 22 or later. A Hermes upgrade that changes Node is checked by the
  smoke suite running `bw`.
- **Known advisories.** `npm audit` reports four high and two low advisories in
  bw's dependencies at 2026.10.1 (multer, reachable only through `bw serve`;
  node-forge; tmp, through inquirer's editor prompt), and 2026.11.1 has the
  same six. The release binary bundles the same packages; image scanners now
  see them.

- **State.** bw keeps its server setting, sign-in and the encrypted vault cache
  in `~/.config/Bitwarden CLI/data.json` in the home volume, so a sign-in
  survives restarts and upgrades. Treat home backups as holding that sign-in.
- **Network.** Every bw command first asks its server for its settings. Without
  `bw config server`, that server is Bitwarden's US cloud
  (`api.bitwarden.com`).

Sign in once from the host. The server line is for self-hosted servers and
Bitwarden's EU cloud (`https://vault.bitwarden.eu`):

```sh
podman exec -it lucoa bw config server https://vault.example.com
podman exec -it lucoa bw login
```

`bw login --apikey` signs in with a personal API key instead (it reads
`BW_CLIENTID` and `BW_CLIENTSECRET`, or asks for them); `bw unlock` then still
needs the master password.

Hermes uses bw in two ways:

- **Its vault.** Hermes detects bw and lists Bitwarden as a login source
  (`hermes vault sources`; `vault.bitwarden` in `config.yaml`). When it needs a
  login it asks for the master password in an interactive chat (messaging
  platforms and cron cannot ask, so the vault stays locked there), keeps the
  session key in memory until 30 minutes idle or the chat ends, and fills the
  password into a browser page without showing it to the model. Those fills
  need Hermes's browser tools, which lucoa has only with a remote browser
  connected ([no browser](#no-browser)).
- **Commands.** Hermes's terminal tool can run `bw`, but bw reads a locked vault
  only with a session key (`BW_SESSION`, from `bw unlock --raw`). Whatever holds
  that key can read every item in the vault, so give one to Hermes only on
  purpose, and prefer a separate Bitwarden account or organization that holds
  only what Hermes should see. Lock again with `bw lock`.

## Speech to text (Parakeet)

The image includes `parakeet-cli` from whisper.cpp 1.9.5 (MIT, including its
bundled ggml; license in `/opt/lucoa/share/whisper.cpp`), 2.5 MB, and a wrapper,
`lucoa-stt`, that Hermes can use as its speech-to-text provider for voice
messages. It runs NVIDIA's Parakeet TDT 0.6B v3 (CC-BY-4.0) in ggml-org's
4-bit (`q4_0`) conversion. That model understands 25 European languages and
detects the language itself.

- **The model is not in the image.** It is 356 MB, so `lucoa-stt` downloads it
  on first use into `~/.hermes/cache/parakeet` (home volume: it survives
  restarts and image upgrades), from the Hugging Face commit pinned in
  `build/versions.env`, and checks its SHA-256. A failed or partial download
  is never used. Fetch it ahead of time (about 15 seconds on the deployment
  host) so the first voice message does not wait:

  ```sh
  podman exec lucoa lucoa-stt --download
  ```

- **What the wrapper does.** `lucoa-stt FILE` converts any format FFmpeg reads
  to 16 kHz mono, transcribes it, and prints the text. If that comes back
  empty (it did on a noisy clip in testing), it retries once with noise
  reduction, loudness normalization and a second of padding. It exits 1 with
  a message when it finds no speech. `LUCOA_STT_THREADS` sets the threads
  (default: the CPU count, at most 4).
- **Speed and memory.** On the deployment host (Intel i3-8100T, 4 threads),
  model loading included: a 4 to 5 second clip took 1.0 to 1.2 seconds and an
  11 second one 2.3 seconds (5.2 seconds when the model was not yet in the
  page cache). Whisper `base.en` in the same build took about 1.8 seconds on
  the short clip, `small.en` about 6. A transcription peaked at about 820 MiB
  of the container's memory, the model's page cache included; nothing stays
  loaded between messages.
- **CPU.** `parakeet-cli` is built for x86-64 with AVX2, FMA, F16C and BMI2
  (Intel Haswell, AMD Excavator and later), not for the build machine only.

To make it Hermes's speech-to-text provider, add this to
`~/.hermes/config.yaml` (merge with an existing `stt:` block) and restart
the container:

```yaml
stt:
  enabled: true
  provider: parakeet
  providers:
    parakeet:
      type: command
      command: "lucoa-stt {input_path}"
      timeout: 600
```

`timeout` is an idle timeout in seconds; 600 leaves room for the first-use
download. Hermes's built-in `local` provider (faster-whisper) is not used: it
would install about 354 MB of Python packages into `~/.hermes/installs` on
first use. Hermes has no transcription tool of its own for the agent, so
scripts and plugins call `lucoa-stt` directly.

## Captcha solving (CapMonster)

lucoa's own Hermes plugin, `capmonster` (source in `plugins/capmonster`),
solves captchas on the page a remote Camofox browser has open, using your
[CapMonster Cloud](https://capmonster.cloud) account. It is a paid service
billed per solve (see CapMonster's price list); unsolved tasks are not
charged, and the tool reports each solve's cost. It provides one tool,
`browser_solve_captcha` (toolset `capmonster`):

1. It reads the captcha from the tab `browser_navigate` opened for the task,
   through Hermes's browser page backend (the path `browser_vault` uses). It
   looks for reCAPTCHA v2 (checkbox and invisible), v3, their Enterprise
   variants, Cloudflare Turnstile, or, with `kind: image` and a CSS selector,
   a text-in-image captcha.
2. It sends the site key and page URL to CapMonster and waits for the answer,
   up to 3 minutes (80 seconds for Turnstile).
3. It puts the token into the page's response fields and calls the widget's
   callback. It does not submit the form: Hermes clicks the button itself
   within about a minute, before the token expires.

**Not supported:**

- hCaptcha: CapMonster Cloud has no hCaptcha solver.
- Cloudflare's full-page "checking your browser" challenge: it needs a
  proxy-bound `cf_clearance` solve.
- Widgets inside iframes: the tool reads only the page's main frame. For a
  widget drawn by script, Hermes can pass `kind` and `site_key`.

**Cost guard.** `detect_only: true` reports what is on the page without
calling CapMonster. A task may solve at most 6 captchas
(`plugins.entries.capmonster.settings.max_solves_per_task` in `config.yaml`).
The tool's description tells the model not to retry more than once.

**The key.**

- It lives in `~/.hermes/.env` as `CAPMONSTER_API_KEY`, never in the image or
  in `config.yaml`. The tool reads it only when it calls CapMonster, and no
  tool result contains it.
- The plugin keeps `plugins.entries.capmonster.settings.api_key_env:
  CAPMONSTER_API_KEY` in `config.yaml`. Hermes treats a `*_key_env` field as
  naming a credential and strips that variable from terminal commands; without
  the field, Hermes would pass the key to every command.
- The token itself goes only into the page; `inject: false` returns it
  instead.

**Setup.** `seed-plugins.sh` places the plugin in `~/.hermes/plugins/capmonster`
under the same rules as the rtk plugin (checksum file
`~/.local/state/lucoa/capmonster.sha256`). It stays off until you turn it on:

```sh
podman exec -it lucoa hermes capmonster setup     # prompts for the key (not echoed), checks it, saves it
podman exec lucoa hermes plugins enable capmonster
podman exec lucoa hermes capmonster status        # key set, withheld from terminal commands, balance
```

Then add `capmonster` to the `platform_toolsets` lists in `config.yaml` that
have `camofox` (for example `cli` and `matrix`), and restart the container.

## Not verified

- real provider sign-ins and a model turn
- a voice message from a messaging platform transcribed through `lucoa-stt`
- messaging platforms
- the rtk plugin rewriting a live agent command
- PhoneDriver driving a real phone from a Hermes turn, and its payment guard through Hermes's approval prompt
- bw signing in to a real server, and Hermes's vault unlocking and listing Bitwarden logins
- a paid CapMonster solve accepted by a real site (detection and token injection were checked on public demo pages; API calls only with an invalid key)
- arm64
