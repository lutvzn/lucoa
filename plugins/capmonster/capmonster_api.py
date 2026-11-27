"""A small CapMonster Cloud API client (createTask, getTaskResult, getBalance) on the standard library.

Request and response shapes follow CapMonster's own Python client
(github.com/CapMonsterCloud/capmonster-python-captcha-solver): JSON POSTs carrying ``clientKey``;
``errorId`` 0 means success; ``status`` is ``processing`` or ``ready``; an HTTP 500 from getTaskResult
means "still processing". The key is never put in an exception, a log line or a return value.
"""

from __future__ import annotations

import json
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Any, Optional

API_URL = "https://api.capmonster.cloud"
USER_AGENT = "lucoa-capmonster/1.0"
HTTP_TIMEOUT = 20.0


class CapMonsterError(Exception):
    """An API error (``code`` is CapMonster's errorCode) or a transport failure (``code`` is ``HTTP``)."""

    def __init__(self, code: str, description: str = "") -> None:
        self.code = code
        self.description = description
        super().__init__(f"{code}: {description}" if description else code)


@dataclass(frozen=True)
class Polling:
    """Wait before the first getTaskResult, interval between polls, overall limit (seconds).

    The values are CapMonster's client defaults for each task type."""

    first: float
    interval: float
    limit: float


POLLING = {
    "RecaptchaV2Task": Polling(1, 3, 180),
    "RecaptchaV2EnterpriseTask": Polling(1, 3, 180),
    "RecaptchaV3TaskProxyless": Polling(1, 3, 180),
    "RecaptchaV3EnterpriseTask": Polling(1, 3, 150),
    "TurnstileTask": Polling(1, 1, 80),
    "ImageToTextTask": Polling(0.35, 0.2, 10),
}

# Worth another createTask after a short wait: CapMonster had no free worker.
_RETRY_CREATE = {"ERROR_NO_SLOT_AVAILABLE"}


def _post(path: str, body: dict[str, Any], *, processing_on_500: bool = False) -> dict[str, Any]:
    request = urllib.request.Request(
        API_URL + path, data=json.dumps(body).encode(), method="POST",
        headers={"Content-Type": "application/json", "Accept": "application/json", "User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(request, timeout=HTTP_TIMEOUT) as response:
            data = json.loads(response.read().decode("utf-8") or "{}")
    except urllib.error.HTTPError as exc:
        if processing_on_500 and exc.code == 500:
            return {"errorId": 0, "status": "processing"}
        # API errors come as JSON with a 4xx status (ERROR_KEY_DOES_NOT_EXIST is a 403).
        try:
            data = json.loads(exc.read().decode("utf-8") or "{}")
        except (ValueError, OSError):
            data = None
        if not (isinstance(data, dict) and data.get("errorId") not in (0, None)):
            raise CapMonsterError("HTTP", f"CapMonster answered HTTP {exc.code} on {path}") from None
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        reason = getattr(exc, "reason", exc)
        raise CapMonsterError("HTTP", f"could not reach CapMonster ({reason})") from None
    except ValueError:
        raise CapMonsterError("HTTP", f"CapMonster sent a response that is not JSON on {path}") from None
    if not isinstance(data, dict):
        raise CapMonsterError("HTTP", f"unexpected CapMonster response on {path}")
    if data.get("errorId") not in (0, None):
        raise CapMonsterError(str(data.get("errorCode") or "ERROR"), str(data.get("errorDescription") or ""))
    return data


def get_balance(key: str) -> float:
    return float(_post("/getBalance", {"clientKey": key}).get("balance", 0.0))


def solve(key: str, task: dict[str, Any], *, sleep=time.sleep, clock=time.monotonic) -> tuple[dict[str, Any], Optional[float]]:
    """Create ``task``, poll until it is ready, and return ``(solution, cost)``; raise on failure."""
    polling = POLLING.get(str(task.get("type")), Polling(1, 3, 180))
    for attempt in range(3):
        try:
            created = _post("/createTask", {"clientKey": key, "task": task})
            break
        except CapMonsterError as exc:
            if exc.code not in _RETRY_CREATE or attempt == 2:
                raise
            sleep(3)
    task_id = created.get("taskId")
    if task_id in (None, ""):
        raise CapMonsterError("ERROR", "createTask returned no taskId")
    deadline = clock() + polling.limit
    sleep(polling.first)
    while True:
        result = _post("/getTaskResult", {"clientKey": key, "taskId": task_id}, processing_on_500=True)
        if result.get("status") == "ready":
            solution = result.get("solution")
            if not isinstance(solution, dict):
                raise CapMonsterError("ERROR", "CapMonster reported the task ready without a solution")
            cost = result.get("cost")
            return solution, float(cost) if isinstance(cost, (int, float, str)) and str(cost) else None
        if clock() >= deadline:
            raise CapMonsterError("TIMEOUT", f"no solution within {polling.limit:.0f} s")
        sleep(polling.interval)
