# geminiweb-think: the unofficial lane

> **Read this before enabling `geminiweb-think`.**
>
> This lane does **not** use an official API. It uses
> [`gemini_webapi`](https://pypi.org/project/gemini-webapi/), a community
> reverse-engineered client, plus your browser's `gemini.google.com` session
> cookies, to drive the Gemini **web app** headlessly.
>
> - This may violate Google's Terms of Service. Your account is yours to risk.
> - Cookies can be invalidated by Google at any time; the lane just stops working.
> - The web app sometimes deflects a prompt it would happily answer over the API.
> - The other three lanes (`gemini-think`, `cursor-think`, `codex-think`) use
>   official, supported CLIs. If unofficial isn't for you, skip this one — the
>   system works fine with three lanes.

## Why bother

A paid Gemini plan (Google AI Pro / Ultra) raises limits on the **web app**, not
the **API**. They are separate products with separate billing. `gemini-think`
uses an API key on its own free tier; when that's drained, `geminiweb-think`
gives you a **completely separate quota pool** — plus the paid tier's top models
and Deep Research (`--deep`).

## Requirements

```
pip install gemini_webapi browser-cookie3
```

`gemini_webapi` pulls in `curl_cffi`. `browser-cookie3` is only needed for the
extraction step below, not at runtime.

## Extract the cookies

> **These cookies are a live login to your Google account.** Treat them like a
> password. Do not print them, paste them into a chat or an issue, or ask an
> AI agent to read them for you: anything an agent prints ends up in its
> transcript.

You need two cookies for the `.google.com` domain, from the browser profile
that is signed into your **paid** Gemini account (account index 0 in that
profile):

| cookie | required | notes |
|---|---|---|
| `__Secure-1PSID` | yes | the session id |
| `__Secure-1PSIDTS` | strongly recommended | rotates ~daily; the wrapper rewrites it in your env file after each call |

The `gemini_webapi` docs suggest taking the cookies from a separate login (for
example a private window that you then close), because the automatic cookie
refresh can sign that browser session out.

### Option A — `browser-cookie3` (scriptable)

Point it at the exact profile's cookie DB (Chrome shown; adjust for your
browser). On macOS this triggers a one-time "Chrome Safe Storage" keychain
prompt — allow it once. The script writes the values straight into the env
file (mode 600) and prints only which cookie names it found, never the values.

```bash
python3 - <<'PY'
import os, browser_cookie3
# Adjust to the profile signed into your paid Gemini account.
cookie_db = os.path.expanduser("~/Library/Application Support/Google/Chrome/Default/Cookies")
env_file = os.path.expanduser("~/.config/secrets/gemini-web.env")
want = ("__Secure-1PSID", "__Secure-1PSIDTS")
jar = browser_cookie3.chrome(cookie_file=cookie_db, domain_name="google.com")
found = {c.name: c.value for c in jar if c.name in want}
os.makedirs(os.path.dirname(env_file), mode=0o700, exist_ok=True)
fd = os.open(env_file, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w") as f:
    f.write("GEMINI_WEB_1PSID=%s\n" % found.get("__Secure-1PSID", ""))
    f.write("GEMINI_WEB_1PSIDTS=%s\n" % found.get("__Secure-1PSIDTS", ""))
os.chmod(env_file, 0o600)
print("wrote %s; found: %s" % (env_file, ", ".join(n for n in want if n in found) or "nothing (wrong profile?)"))
PY
```

Chrome profiles live at `~/Library/Application Support/Google/Chrome/<Profile>/`
(macOS) or `~/.config/google-chrome/<Profile>/` (Linux). If you have several,
check each profile's `Preferences` file for the account email, or just try them.

### Option B — DevTools (manual)

1. Open `gemini.google.com`, signed into the paid account.
2. DevTools → Application → Cookies → `https://gemini.google.com`.
3. Copy the **Value** of `__Secure-1PSID` and `__Secure-1PSIDTS` straight into
   the env file below with a text editor.

## Store them

```bash
# ~/.config/secrets/gemini-web.env   (chmod 600)
GEMINI_WEB_1PSID=<value>
GEMINI_WEB_1PSIDTS=<value>
```

The installer creates this file empty, with mode 600, outside the repo. It is
sourced by bash, so keep it to `NAME=value` lines. Never copy it into a repo;
this repo's `.gitignore` excludes `*.env` files as a backstop.

`gemini_webapi` also stores the cookies it refreshes in its own cache folder on
disk. Set `GEMINI_COOKIE_PATH` to choose that folder, and keep it private.

## Test

```bash
geminiweb-think "reply with one word: PONG"
geminiweb-think -e high "a hard reasoning question"     # gemini-pro-advanced + extended thinking
geminiweb-think --deep "a research question"            # Deep Research (minutes)
```

## When it breaks

- **Auth errors / "cookie" / "1psid" in stderr** → your cookies expired or
  rotated. Re-extract both and update the env file.
- **"having a hard time fulfilling your request"** → the web app deflected. Try
  `-e high`, rephrase, or fall back to another lane.
- **`fetch failed` / connection errors inside a sandbox** → run the call
  un-sandboxed; `gemini.google.com` is usually not on an agent sandbox's
  network allowlist.
