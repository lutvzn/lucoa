"""``browser_solve_captcha``: find the captcha on the task's Camofox page, have CapMonster Cloud solve
it, and put the answer into the page.

The page is reached through core's browser page backend registry (the seam ``browser_vault`` uses),
so the tool works on whatever tab ``browser_navigate`` opened for this task. The API key is read with
``get_secret`` at call time and goes only to CapMonster; the token goes only into the page unless the
caller asks for it with ``inject: false``.
"""

from __future__ import annotations

import json
import logging
import threading
from typing import Any, Optional

from . import capmonster_api as api
from . import capmonster_page as page

logger = logging.getLogger(__name__)

KEY_ENV = "CAPMONSTER_API_KEY"
DEFAULT_MAX_SOLVES = 6
_KINDS = ("auto", "recaptcha_v2", "recaptcha_v3", "turnstile", "image")

SCHEMA = {
    "name": "browser_solve_captcha",
    "description": (
        "Solve a captcha on the current browser page with the owner's paid CapMonster Cloud account, "
        "then put the answer into the page (the form is NOT submitted: click the submit/verify button "
        "yourself afterwards, within about a minute, before the token expires). Requires "
        "browser_navigate first. Supports reCAPTCHA v2 (checkbox and invisible), reCAPTCHA v3, their "
        "Enterprise variants, Cloudflare Turnstile widgets, and text-in-image captchas. hCaptcha and "
        "Cloudflare's full-page 'checking your browser' challenge are not supported. "
        "Every solve costs the owner money: call it only when a captcha blocks a task the owner asked "
        "for, use detect_only first if unsure what is on the page, and do not retry more than once for "
        "the same captcha. For reCAPTCHA v3 the page_action must match the action the site uses "
        "(look for grecaptcha.execute(key, {action: ...}) in the page's scripts)."
    ),
    "parameters": {
        "type": "object",
        "properties": {
            "kind": {"type": "string", "enum": list(_KINDS),
                     "description": "Which captcha to solve. 'auto' (default) detects it; 'image' needs image_selector."},
            "detect_only": {"type": "boolean",
                            "description": "Only report what captchas are on the page; nothing is sent to CapMonster and nothing is charged."},
            "site_key": {"type": "string",
                         "description": "Override the detected site key (for widgets rendered by script that detection cannot see)."},
            "page_action": {"type": "string",
                            "description": "reCAPTCHA v3 / Enterprise or Turnstile action (v3 default: the detected one, else 'verify')."},
            "min_score": {"type": "number", "description": "reCAPTCHA v3 minimum score, 0.1-0.9 (default 0.7)."},
            "enterprise": {"type": "boolean", "description": "Force reCAPTCHA Enterprise on or off (default: detected)."},
            "image_selector": {"type": "string",
                               "description": "kind=image: CSS selector of the captcha image (img, canvas, or element with a background image)."},
            "answer_selector": {"type": "string",
                                "description": "kind=image: CSS selector of the text field to type the answer into (optional)."},
            "case_sensitive": {"type": "boolean", "description": "kind=image: the answer is case sensitive."},
            "numeric": {"type": "boolean", "description": "kind=image: the answer is digits only."},
            "inject": {"type": "boolean",
                       "description": "Put the token into the page (default true). false returns the token instead."},
        },
        "required": [],
    },
}

_solves: dict[str, int] = {}
_solves_lock = threading.Lock()


def _key() -> Optional[str]:
    try:
        from agent.secret_scope import get_secret
        value = get_secret(KEY_ENV)
    except Exception as exc:  # noqa: BLE001 -- no scope (multiplex) or an older core: treat as unset
        logger.debug("capmonster: could not read %s (%s)", KEY_ENV, type(exc).__name__)
        return None
    return value.strip() if isinstance(value, str) and value.strip() else None


def check_available() -> bool:
    return _key() is not None


def _result(**fields: Any) -> str:
    return json.dumps(fields, ensure_ascii=False)


def _error(message: str, **fields: Any) -> str:
    return _result(success=False, error=message, **fields)


_ERROR_HINTS = {
    "ERROR_ZERO_BALANCE": "The CapMonster balance is empty. Tell the owner to top it up; do not retry.",
    "ERROR_KEY_DOES_NOT_EXIST": "The CapMonster API key is wrong. Tell the owner to run: hermes capmonster setup",
    "ERROR_WRONG_CAPTCHA_ID": "CapMonster lost the task; one retry is reasonable.",
    "ERROR_CAPTCHA_UNSOLVABLE": "CapMonster could not solve it (not charged). One retry is reasonable; if the page "
                                "changed, run detect_only first.",
    "ERROR_IP_BANNED": "CapMonster has banned this server's IP for too many bad requests. Stop and tell the owner.",
    "ERROR_NO_SUCH_METHOD": "CapMonster rejected the request type. Stop and tell the owner.",
    "ERROR_DOMAIN_NOT_ALLOWED": "CapMonster refuses captchas from this site. Stop and tell the owner.",
    "TIMEOUT": "No solution in time (not charged). One retry is reasonable.",
    "HTTP": "CapMonster could not be reached. Try once more later.",
}


def _page_backend(task_id: Optional[str]):
    try:
        from agent.browser_page_registry import backend_for_task
    except ImportError:
        return None
    return backend_for_task(task_id or "")


def _evaluate(backend, task_id: Optional[str], expression: str) -> Any:
    return backend.evaluate(task_id or "", expression, secret=False)


def _windows_ua(ua: str) -> Optional[str]:
    """CapMonster accepts only current Windows browser user agents; anything else is left out."""
    return ua if "Windows NT" in ua else None


def _api_domain(found: dict) -> Optional[str]:
    domain = str(found.get("apiDomain") or "")
    return domain if domain.endswith("recaptcha.net") else None


def _pick(detected: dict, kind: str, site_key: str) -> tuple[str, dict]:
    """Choose ``(kind, widget)`` from the detection, honouring an explicit kind and site key."""
    recaptcha = [r for r in detected.get("recaptcha") or [] if isinstance(r, dict)]
    turnstile = [t for t in detected.get("turnstile") or [] if isinstance(t, dict)]
    if kind == "turnstile" or (kind == "auto" and turnstile and not recaptcha):
        pool = turnstile
        chosen = "turnstile"
    elif kind in ("recaptcha_v2", "recaptcha_v3"):
        wanted = kind[-2:]
        pool = [r for r in recaptcha if r.get("version") == wanted] or recaptcha
        chosen = kind
    elif kind == "auto" and recaptcha:
        visible = [r for r in recaptcha if r.get("version") == "v2" and not r.get("invisible")]
        pool = visible or recaptcha
        chosen = "recaptcha_" + str(pool[0].get("version") or "v2")
    else:
        return "", {}
    widget = next((w for w in pool if w.get("siteKey") == site_key), None) if site_key else None
    if widget is None:
        widget = dict(pool[0]) if pool else {}
        if site_key:
            widget["siteKey"] = site_key
    return chosen, widget


def _task(kind: str, widget: dict, detected: dict, args: dict) -> dict:
    url = str(detected.get("url") or "")
    key = str(widget.get("siteKey") or "")
    ua = _windows_ua(str(detected.get("userAgent") or ""))
    enterprise = bool(args["enterprise"]) if isinstance(args.get("enterprise"), bool) else bool(widget.get("enterprise"))
    action = str(args.get("page_action") or widget.get("action") or "")
    task: dict[str, Any]
    if kind == "turnstile":
        task = {"type": "TurnstileTask", "websiteURL": url, "websiteKey": key}
        if action:
            task["pageAction"] = action
        if widget.get("cData"):
            task["data"] = str(widget["cData"])
    elif kind == "recaptcha_v3":
        try:
            score = min(0.9, max(0.1, float(args.get("min_score", 0.7))))
        except (TypeError, ValueError):
            score = 0.7
        task = {"type": "RecaptchaV3EnterpriseTask" if enterprise else "RecaptchaV3TaskProxyless",
                "websiteURL": url, "websiteKey": key, "minScore": round(score, 1), "pageAction": action or "verify"}
        return task
    elif enterprise:
        task = {"type": "RecaptchaV2EnterpriseTask", "websiteURL": url, "websiteKey": key}
        if widget.get("dataS"):
            task["enterprisePayload"] = {"s": str(widget["dataS"])}
        if _api_domain(widget):
            task["apiDomain"] = _api_domain(widget)
        if action:
            task["pageAction"] = action
    else:
        task = {"type": "RecaptchaV2Task", "websiteURL": url, "websiteKey": key}
        if widget.get("invisible"):
            task["isInvisible"] = True
        if widget.get("dataS"):
            task["recaptchaDataSValue"] = str(widget["dataS"])
    if ua:
        task["userAgent"] = ua
    return task


def _count_solve(task_id: Optional[str], limit: int) -> bool:
    with _solves_lock:
        used = _solves.get(task_id or "", 0)
        if used >= limit:
            return False
        _solves[task_id or ""] = used + 1
        return True


def _summary(detected: dict) -> dict:
    keep = ("siteKey", "version", "invisible", "enterprise", "action")
    return {
        "url": detected.get("url"),
        "recaptcha": [{k: r[k] for k in keep if r.get(k) not in (None, "")} for r in detected.get("recaptcha") or []],
        "turnstile": [{k: t[k] for k in ("siteKey", "action") if t.get(k)} for t in detected.get("turnstile") or []],
        "hcaptcha": bool(detected.get("hcaptcha")),
        "cloudflare_challenge": bool(detected.get("cloudflareChallenge")),
        "iframes": detected.get("iframes", 0),
    }


def make_handler(max_solves):
    """``max_solves()`` returns the per-task limit (plugin setting ``max_solves_per_task``)."""

    def handle(args: dict, **kw: Any) -> str:
        task_id = kw.get("task_id")
        kind = str(args.get("kind") or "auto")
        if kind not in _KINDS:
            return _error(f"kind must be one of {', '.join(_KINDS)}")
        backend = _page_backend(task_id)
        if backend is None:
            return _error("No browser page is open for this task. Call browser_navigate first.")

        if kind == "image":
            return _solve_image(backend, task_id, args, max_solves)

        try:
            detected = page.as_dict(_evaluate(backend, task_id, page.DETECT))
        except Exception as exc:  # noqa: BLE001 -- page backend failure text is safe to show
            return _error(f"Could not inspect the page: {str(exc)[:300]}")
        summary = _summary(detected)
        if args.get("detect_only"):
            return _result(success=True, detected=summary)

        site_key = str(args.get("site_key") or "").strip()
        chosen, widget = _pick(detected, kind, site_key)
        if not chosen and site_key and kind in ("auto", "recaptcha_v2", "recaptcha_v3", "turnstile"):
            chosen = "turnstile" if site_key.startswith("0x") or kind == "turnstile" else (
                kind if kind != "auto" else "recaptcha_v2")
            widget = {"siteKey": site_key}
        if not chosen or not widget.get("siteKey"):
            if detected.get("cloudflareChallenge"):
                return _error("This is Cloudflare's full-page challenge, which needs a proxy-bound cf_clearance "
                              "solve; not supported. Wait a few seconds and take a new snapshot: it often passes "
                              "on its own in Camofox.", detected=summary)
            if detected.get("hcaptcha"):
                return _error("The page has an hCaptcha, which CapMonster Cloud does not solve.", detected=summary)
            return _error("No reCAPTCHA or Turnstile found in the page's main frame. If the widget is drawn by "
                          "script, pass kind and site_key; for an image captcha use kind=image with image_selector.",
                          detected=summary)

        key = _key()
        if not key:
            return _error("CAPMONSTER_API_KEY is not set. Tell the owner to run: hermes capmonster setup")
        if not _count_solve(task_id, max_solves()):
            return _error(f"Solve limit reached for this task ({max_solves()}). Stop and tell the owner.")
        task = _task(chosen, widget, detected, args)
        try:
            solution, cost = api.solve(key, task)
        except api.CapMonsterError as exc:
            return _error(f"CapMonster: {exc}", hint=_ERROR_HINTS.get(exc.code, ""), kind=chosen)
        token = str(solution.get("gRecaptchaResponse") or solution.get("token") or "")
        if not token:
            return _error("CapMonster returned no token.", kind=chosen)

        out: dict[str, Any] = {"success": True, "kind": chosen, "task_type": task["type"],
                               "site_key": task["websiteKey"], "cost_usd": cost, "token_length": len(token)}
        if chosen == "recaptcha_v3":
            out["page_action"] = task["pageAction"]
        if args.get("inject", True) is False:
            out["token"] = token
            return _result(**out)
        inject_kind = "recaptcha_v2_invisible" if chosen == "recaptcha_v2" and widget.get("invisible") else chosen
        try:
            out["injected"] = page.as_dict(_evaluate(backend, task_id, page.inject(inject_kind, token, task["websiteKey"])))
        except Exception as exc:  # noqa: BLE001
            return _error(f"Solved, but putting the token into the page failed: {str(exc)[:300]}", **out)
        out["next"] = ("Token is in the page. Now click the form's submit/verify button (take a snapshot to find "
                       "it); the token expires in about a minute.")
        return _result(**out)

    return handle


def _solve_image(backend, task_id: Optional[str], args: dict, max_solves) -> str:
    selector = str(args.get("image_selector") or "").strip()
    if not selector:
        return _error("kind=image needs image_selector (a CSS selector of the captcha image).")
    try:
        captured = page.as_dict(_evaluate(backend, task_id, page.capture_image(selector)))
    except Exception as exc:  # noqa: BLE001
        return _error(f"Could not read the image: {str(exc)[:300]}")
    body = captured.get("body")
    if not isinstance(body, str) or not body:
        return _error(f"Could not read the image: {captured.get('error') or 'empty'}")
    if args.get("detect_only"):
        return _result(success=True, image_bytes=len(body) * 3 // 4)
    key = _key()
    if not key:
        return _error("CAPMONSTER_API_KEY is not set. Tell the owner to run: hermes capmonster setup")
    if not _count_solve(task_id, max_solves()):
        return _error(f"Solve limit reached for this task ({max_solves()}). Stop and tell the owner.")
    task: dict[str, Any] = {"type": "ImageToTextTask", "body": body}
    if args.get("case_sensitive"):
        task["Case"] = True
    if args.get("numeric"):
        task["numeric"] = 1
    try:
        solution, cost = api.solve(key, task)
    except api.CapMonsterError as exc:
        return _error(f"CapMonster: {exc}", hint=_ERROR_HINTS.get(exc.code, ""), kind="image")
    text = str(solution.get("text") or "")
    out: dict[str, Any] = {"success": True, "kind": "image", "text": text, "cost_usd": cost}
    answer = str(args.get("answer_selector") or "").strip()
    if answer and text:
        try:
            out["filled"] = page.as_dict(_evaluate(backend, task_id, page.fill_text(answer, text)))
        except Exception as exc:  # noqa: BLE001
            out["filled"] = {"error": str(exc)[:300]}
    return _result(**out)
