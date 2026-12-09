# Stage 1 audit: CCTV People Analytics

Static read of `app.py`, `history.py`, workers, Docker/nginx/MediaMTX config, install scripts, front end. 40 existing tests pass. Live site (`stream.bwcegpolice.com:8080`) not probed. No scanners (bandit / pip-audit) run yet.

Scope note: this repo is the CCTV product only. Drone analytics, SOS alerts and the 4th product are not here, so Stages 3 and 5 for them need their repos.

## Security

| # | Sev | Finding | Where | Fix (stage) |
|---|---|---|---|---|
| S1 | High | Default login `admin` / `admin123` is public in the repo, `.env.example`, compose fallback, and install.sh prints it. Nothing forces a change. | `app.py:1047`, `docker-compose.yml`, `install.sh:73` | install.sh generates a random password; app refuses to start with the default when bound off-localhost (2) |
| S2 | High | Session signing key is `sha256(user+password)` when `SECRET_KEY` unset. One captured cookie lets an attacker guess the password offline. | `app.py:1055` | Random key persisted in `config/` (2) |
| S3 | High | No login rate limit. Failed login does `time.sleep(1)` inside one of 64 threads, so a login flood starves video and API for everyone. | `app.py:1084-1091` | Per-IP lockout in nginx `limit_req` plus app counter; no sleeping a worker thread (2) |
| S4 | High | Plain HTTP only. Password and session cookie cross the network in clear text. No `Secure` cookie flag, no HSTS, no CSP / X-Frame-Options / nosniff. | `docker/nginx.conf`, `app.py:1049` | TLS at the gateway, `SESSION_COOKIE_SECURE`, security headers (2) |
| S5 | Med | One shared account. Any viewer can edit cameras, rewrite NVR credentials, download reports. No roles, no audit log of who changed what. | `app.py:1152-1285` | Viewer / operator / admin roles, audit log table (2) |
| S6 | Med | Camera passwords stored plaintext in `config/cameras.json` and inside MediaMTX path sources. MediaMTX API (`:9997`) allows any container in `172.16.0.0/12` with no auth, so any container on the Docker network can read them. | `mediamtx.example.yml`, `app.py:989` | MediaMTX API user/pass, encrypt credentials at rest or move to Docker secret (2) |
| S7 | Med | `/api/sources/test` probes any host/port a logged-in user types: internal port scan / SSRF aid. | `app.py:1273` | Allow-list private ranges only, rate limit, block link-local and `mediamtx` (2) |
| S8 | Med | `torch.load` without `weights_only=True` (pickle code execution if a weight file is swapped). Checksums are checked only at install time, not at start. `yolov8n.pt` is committed to git. | `fusion/models.py:174,181,189`, `gate_worker.py:19` | `weights_only=True`, verify sha256 at startup, pull YOLO weights like the others (2) |
| S9 | Low | Unpinned supply chain: `torch` unpinned, `requirements` use `>=`, images `mediamtx:1`, `nginx:stable`, installer is `curl \| sudo bash` from `main`. | `Dockerfile`, `requirements.txt`, `install.sh` | Pin versions, lockfile, tagged releases (2) |
| S10 | Low | `set-password.sh 'pw'` leaves the password in shell history and `ps`; installer echoes it. `/logout` accepts GET (logout CSRF). No CSRF token (SameSite=Lax only). | `scripts/set-password.sh`, `app.py:1098` | Prompt-only, POST-only logout (2) |
| S11 | Info | No XSS found: front end writes names with `textContent`; `innerHTML` only for static templates and numbers. Redirect check is sound. Camera URL building quotes credentials and is rtsp-only. | `analytics.js` | Keep; add CSP to lock it in |

## Reliability, performance, bugs

| # | Sev | Finding | Where | Fix (stage) |
|---|---|---|---|---|
| P1 | High | One gunicorn worker, 64 threads, `--timeout 0`. Every MJPEG stream and blocking HLS/authz request pins a thread for up to 25 s. 64 viewers (or a login flood) freeze the dashboard. | `docker/entrypoint.sh`, `app.py:1109,1309,1350` | Cap MJPEG viewers, move blocking waits out of request threads, raise capacity (2/3) |
| P2 | Med | `/hls/<id>/<name>` in Flask reads each segment fully into RAM through `urllib`, and nginx already serves `/hls/` directly. The route is probably dead code and a memory risk if reached. | `app.py:1309-1331` | Confirm unreachable, delete (2) |
| P3 | High | Counts are "permanent" but history is one SQLite file in `config/` with no backup, no integrity check, no retention. Disk loss = all history gone. | `history.py` | Nightly `.backup` plus off-box copy, integrity check at start (2) |
| P4 | Med | Silent failures: bare `except Exception` / `pass` in loops, `--access-logfile /dev/null`, `stderr=DEVNULL` for ffmpeg. Errors and who-did-what are invisible. | `app.py:676,709,825,915,963,475,482`, `entrypoint.sh` | Structured JSON logs, request log, ffmpeg stderr to log (2) |
| P5 | Med | `/healthz` returns "ok" even when workers, MediaMTX or cameras are dead. No metrics, no alert when cameras go offline. | `app.py:1104` | Real health (engine alive, hub reachable, cameras online), Prometheus-style `/metrics`, alert hook (2) |
| P6 | Med | `history.py` opens a new SQLite connection per camera write. Fine now, adds up at 40 cameras; batch in one transaction. | `history.py:31-50` | Batch flush (3) |
| P7 | Med | `app.py` is a 1387-line monolith (config, hub client, capture, engine, routes). Hard to test and review; time and space cost lives in loops that cannot be profiled apart. | `app.py` | Split into modules before bigger refactors (3) |
| P8 | Low | Test gaps: 40 tests, almost none for auth, `/api/sources`, report CSV, authz, rate limit. No CI; no bandit / pip-audit step. | `test_*.py` | Add endpoint tests + CI (2) |
| P9 | Low | Detector cost: `GATE_IMGSZ=960` with 12 cameras on CPU; known gate-count accuracy and double-count of overlapping density cameras are documented but unmeasured. | `README.md` | Benchmark, accuracy set (3) |

## Stage 2 progress

P3, P4, P5 fixed: daily-named SQLite backups every 6 h (14 kept) plus integrity check and automatic restore at start; timestamped logs (optional JSON), audit line for every change request, ffmpeg errors logged with passwords masked; `/healthz` now reflects real state (503 only when counting is broken) and `/api/health` gives detail. Not done from P5: a Prometheus `/metrics` endpoint and an alert hook; off-box backup copy is a documented `rsync`, not automated.

S6, S7, S8 fixed: MediaMTX control API needs its own password (`MEDIAMTX_API_PASS`, written to `.env` and `config/mediamtx.yml` by install.sh); camera host check refuses this server's own addresses and Docker service names, and at most two connection tests run at once; weights load with `weights_only=True` and are checked against `weights.sha256` before use (`yolov8n.pt` is still a pickle loaded by ultralytics: it is committed to git, so git pins it). Camera passwords are still stored plaintext in `config/cameras.json` (mode 600).

S1, S2, S3, S4 fixed (login hardening): password guard + generated password, random persisted session key, per-address lockout + nginx rate limit, security headers/CSP, optional HTTPS override, Secure cookie. Needs certificates from you to turn HTTPS on; the live site stays HTTP until then.

## Suggested order (Stage 2 first slice)

1. S1, S2, S3, S4: login hardening and TLS (one change set).
2. S8, S6, S7: weights loading, MediaMTX auth, probe limits.
3. P3, P4, P5: backup, logging, real health check.
4. P1, P2: thread capacity and dead route.
5. S5: roles and audit log.
6. S9, P8: pinning and CI.
