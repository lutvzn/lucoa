"""capmonster: solve captchas on the Camofox page with CapMonster Cloud (lucoa's plugin).

Registers the ``browser_solve_captcha`` tool (toolset ``capmonster``, offered only while
``CAPMONSTER_API_KEY`` is set) and ``hermes capmonster setup|status``.

The key lives in the profile's ``.env``. Hermes's terminal scrub does not know the name on its own,
so the plugin keeps ``plugins.entries.capmonster.settings.api_key_env: CAPMONSTER_API_KEY`` in
config.yaml: a ``*_key_env`` field names a credential, and Hermes then strips that variable from
terminal commands, so the model cannot print it.
"""

from __future__ import annotations

import argparse
import logging

logger = logging.getLogger(__name__)

TOOLSET = "capmonster"


def _ensure_scrub_pointer(ctx) -> None:
    from .capmonster_tool import KEY_ENV
    try:
        if ctx.get_config("api_key_env") != KEY_ENV:
            ctx.set_config("api_key_env", KEY_ENV)
    except Exception as exc:  # noqa: BLE001 -- a read-only config must not stop the plugin loading
        logger.warning("capmonster: could not record api_key_env in config.yaml (%s); "
                       "terminal commands may see %s", exc, KEY_ENV)


def _max_solves(ctx):
    from .capmonster_tool import DEFAULT_MAX_SOLVES

    def read() -> int:
        try:
            return max(1, int(ctx.get_config("max_solves_per_task", DEFAULT_MAX_SOLVES)))
        except (TypeError, ValueError):
            return DEFAULT_MAX_SOLVES
    return read


def _setup_cli(parser: argparse.ArgumentParser) -> None:
    sub = parser.add_subparsers(dest="capmonster_command")
    sub.add_parser("setup", help="Save CAPMONSTER_API_KEY to this profile's .env (prompted, not echoed)")
    sub.add_parser("status", help="Show whether the key is set and the account balance")


def _make_cli_handler(ctx):
    from . import capmonster_api as api
    from .capmonster_tool import KEY_ENV, _key

    def status() -> int:
        key = _key()
        pointer = ctx.get_config("api_key_env") == KEY_ENV
        print(f"{KEY_ENV}: {'set' if key else 'not set (run: hermes capmonster setup)'}")
        print(f"Withheld from terminal commands: {'yes' if pointer else 'no (run: hermes capmonster setup)'}")
        if not key:
            return 1
        try:
            print(f"Balance: ${api.get_balance(key):.4f}")
        except api.CapMonsterError as exc:
            print(f"Balance: unavailable ({exc})")
            return 1
        return 0

    def setup() -> int:
        from hermes_cli.gateway_setup_wizard import save_env_values
        from hermes_cli.setup import prompt

        key = (prompt("CapMonster Cloud API key (from https://capmonster.cloud)", "", password=True) or "").strip()
        if not key:
            print("No key entered; nothing changed.")
            return 1
        try:
            balance = api.get_balance(key)
        except api.CapMonsterError as exc:
            print(f"CapMonster rejected the key or could not be reached ({exc}); nothing saved.")
            return 1
        save_env_values(**{KEY_ENV: key})
        ctx.set_config("api_key_env", KEY_ENV)
        print(f"Saved {KEY_ENV} to this profile's .env (balance ${balance:.4f}).")
        print("Turn the tool on with: hermes plugins enable capmonster, and add the toolset 'capmonster' "
              "to the platforms that should have it (hermes tools). Restart the gateway to pick up the key.")
        return 0

    def handle(args: argparse.Namespace) -> int:
        if getattr(args, "capmonster_command", None) == "setup":
            return setup()
        return status()
    return handle


def register(ctx) -> None:
    from . import capmonster_tool as tool

    _ensure_scrub_pointer(ctx)
    ctx.register_tool(name=tool.SCHEMA["name"], toolset=TOOLSET, schema=tool.SCHEMA,
                      handler=tool.make_handler(_max_solves(ctx)), check_fn=tool.check_available, emoji="🧩")
    ctx.register_cli_command(
        name="capmonster", help="Set up and check the CapMonster Cloud captcha solver",
        description="CapMonster Cloud: save the API key (kept out of terminal commands) and show the balance.",
        setup_fn=_setup_cli, handler_fn=_make_cli_handler(ctx))


__all__ = ["register"]
