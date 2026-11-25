# Python and tools for Hermes

Hermes works through its dashboard (and any messaging platforms you connect):
there is no SSH or terminal login (see [hermes.md](hermes.md)). The tools below
are for the commands Hermes runs, which run as `lutvzn` with `/workspace` as the
working directory. From the host,
`podman exec -it lucoa /bin/bash` gives a maintenance shell with the same tools.

Add model providers in the dashboard or with `hermes setup`. To supply an API
key through the environment instead, put it in `.env` (Compose reads it as an
`env_file`) or in the Quadlet's `EnvironmentFile`. The base Compose service does
**not** forward arbitrary host API keys. Never pass credentials as image build
arguments.

## Python with uv

`python3`, `uv`, and `uvx` are on PATH for Hermes's commands. As in Hermes's
official image, `python3` is Hermes's own Python 3.14 (`/usr/local/bin/python3`,
a link into `/opt/hermes/tools`); there is no Debian Python. The image owns it,
so install packages into a virtual environment, not into it.

```sh
cd /workspace/my-project
uv venv --python /usr/local/bin/python3
uv pip install requests
.venv/bin/python -c 'import requests; print(requests.__version__)'

# A project with pyproject.toml and uv.lock:
uv sync --locked
uv run python main.py

# An isolated Python CLI tool:
uvx ruff --version
```

Virtual environments under `/workspace` persist. uv's cache and user tools live
in the persisted home; `~/.local/bin` is already on PATH. Downloads need network
access. Prefer the included Python; other versions depend on uv's
platform-specific download availability.

The base is Debian (glibc), so standard `manylinux` wheels apply. Native
extensions without wheels need extra build dependencies; compilers are not
bundled.
Recreate virtual environments after an image update changes the Python version, and
do not reuse environments created on incompatible hosts.
