# Sitewright for Discourse

A small Discourse plugin for the forum of someone who runs [Sitewright](https://github.com/ghostinator/Sitewright). It only answers questions that Sitewright asks, and only when the question carries a correct signature. **It never calls out to anything.**

What it can do, each behind a switch that is **off** after install:

| Switch (Admin → Settings → Plugins) | What it does |
|---|---|
| `sitewright_enabled` | Master switch. Off: every address of the plugin answers "Not found". |
| `sitewright_log_404s` | Counts the addresses visitors asked for that were not found, so Sitewright can list them on its 404 page. Stores the **path only**: no IP address, no user agent, no query string. The newest 500 paths are kept for 30 days (in Redis). |
| `sitewright_noindex` | Adds `X-Robots-Tag: noindex` to the pages Sitewright lists ("Pages to leave out"). Visitors still see them. A header Discourse already set is left alone. |

Always available once enabled and signed: the plugin version and the Discourse version (so Sitewright can tell you when to update).

## Install

Back up the forum first (Admin → Backups). Then on the forum's server, in `/var/discourse/containers/app.yml`, add the clone line under `hooks → after_code`, **pinned to a release** so a later change on `main` never alters your forum on its next rebuild:

```yaml
hooks:
  after_code:
    - exec:
        cd: $home/plugins
        cmd:
          - git clone --branch v1.0.0 --depth 1 https://github.com/ghostinator/sitewright-discourse.git
```

Then `cd /var/discourse && ./launcher rebuild app` (use your container's name). The forum is unavailable while it rebuilds.

After it is back: Admin → Settings → search "sitewright". In Sitewright (Sites → your forum → Sitewright plugin) press **Connect**; it shows a 64-character secret once. Paste it into `sitewright_secret`, turn on `sitewright_enabled`, then turn on the other switches you want and press **Check plugin** in Sitewright.

## Roll back

Delete the `git clone` line from `app.yml` and rebuild; the forum is as it was. (Or restore the backup you took.) Turning `sitewright_enabled` off already stops every answer and every counter, without a rebuild.

## How requests are checked

Routes are `GET /sitewright/v1/status`, `GET /sitewright/v1/404s?since_seq=&limit=` and `POST /sitewright/v1/noindex`, served by a plain Rack app (none of the forum's login, CSRF or page filters apply). Each request needs `X-Sitewright-Signature: t=<unix time>,n=<nonce>,s=<hex>` where `s = HMAC-SHA256(secret, METHOD "\n" route "\n" t "\n" nonce "\n" sha256(raw body))`, compared in constant time, within 5 minutes of the forum's clock. A nonce is accepted once (Redis `SET NX`, 10 minutes). Without a valid signature even the version is not shown.

Do-not-index rules are paths where `*` matches anything (never a regular expression): at most 200 rules, 300 characters each, 5 stars each, and matching has a time limit.

## Tests

```
ruby test/run.rb
```

runs without Discourse: the signature (including a value made by Sitewright's own PHP for the same input), the rule matching and the 404 counter. The parts that need a running forum (routes, the request hook and the header) follow Discourse's own plugin API and are only syntax-checked here; try them on your forum with `sitewright_enabled` off, then on.

MIT licensed.
