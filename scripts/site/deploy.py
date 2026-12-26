#!/usr/bin/env python3
"""Deploys site/ (the landing page) to Cloudflare Pages at outofthecradlegame.com.

.github/workflows/site.yml runs this on every merge to main that changes the site. It is safe to
re-run: each step looks first and only creates what is missing, so the first run also does the
one-time setup (the Pages project, both custom domains and their DNS records).

It never overwrites a DNS record it did not make. If a name already points somewhere else, it
stops and says so.

Needs CLOUDFLARE_API_TOKEN, a token with Zone:Read and DNS:Edit on the domain and Cloudflare
Pages:Edit on the account. The account id comes from the domain, so it is not a second secret.

Usage (from the repo root): CLOUDFLARE_API_TOKEN=... python3 scripts/site/deploy.py
"""
import json
import os
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

DOMAIN = "outofthecradlegame.com"
HOSTNAMES = [DOMAIN, "www." + DOMAIN]
PROJECT = "outofthecradlegame"
BRANCH = "main"
SITE_DIR = "site"
WRANGLER = "wrangler@4.173.1"
API = os.environ.get("CLOUDFLARE_API_BASE_URL", "https://api.cloudflare.com/client/v4")
TIMEOUT_SECONDS = 30


class ApiError(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status


def call(method, path, body=None):
    request = urllib.request.Request(
        API + path,
        method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={
            "Authorization": "Bearer " + os.environ["CLOUDFLARE_API_TOKEN"],
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=TIMEOUT_SECONDS) as response:
            return json.load(response)["result"]
    except urllib.error.HTTPError as error:
        text = error.read().decode(errors="replace")
        try:
            text = "; ".join(e["message"] for e in json.loads(text)["errors"]) or text
        except (ValueError, KeyError, TypeError):
            pass
        raise ApiError(error.code, f"{method} {path}: HTTP {error.code}: {text}") from None


def find_zone():
    zones = call("GET", "/zones?" + urllib.parse.urlencode({"name": DOMAIN}))
    if not zones:
        sys.exit(f"The token cannot see {DOMAIN}. Give it Zone:Read and DNS:Edit on that domain.")
    return zones[0]["id"], zones[0]["account"]["id"]


def ensure_project(account):
    try:
        project = call("GET", f"/accounts/{account}/pages/projects/{PROJECT}")
    except ApiError as error:
        if error.status != 404:
            raise
        print(f"Creating the Pages project {PROJECT}")
        project = call(
            "POST",
            f"/accounts/{account}/pages/projects",
            {"name": PROJECT, "production_branch": BRANCH},
        )
    # Cloudflare adds a suffix when the plain name is taken, so read the address, never build it.
    return project["subdomain"]


def upload(account):
    command = ["npx", "--yes", WRANGLER, "pages", "deploy", SITE_DIR]
    command += ["--project-name", PROJECT, "--branch", BRANCH]
    subprocess.run(command, check=True, env={**os.environ, "CLOUDFLARE_ACCOUNT_ID": account})


def ensure_dns(zone, hostname, target):
    records = call("GET", f"/zones/{zone}/dns_records?" + urllib.parse.urlencode({"name": hostname}))
    addresses = [r for r in records if r["type"] in ("A", "AAAA", "CNAME")]
    if not addresses:
        print(f"Pointing {hostname} at {target}")
        record = {"type": "CNAME", "name": hostname, "content": target, "proxied": True}
        call("POST", f"/zones/{zone}/dns_records", record)
    elif [r["content"] for r in addresses] != [target]:
        current = ", ".join(f"{r['type']} {r['content']}" for r in addresses)
        sys.exit(f"{hostname} already points to {current}. Remove that DNS record, then run this again.")


def ensure_domains(account, zone, target):
    path = f"/accounts/{account}/pages/projects/{PROJECT}/domains"
    attached = {domain["name"] for domain in call("GET", path)}
    for hostname in HOSTNAMES:
        ensure_dns(zone, hostname, target)
        if hostname not in attached:
            print(f"Connecting {hostname}")
            call("POST", path, {"name": hostname})


def main():
    if not os.environ.get("CLOUDFLARE_API_TOKEN"):
        sys.exit("CLOUDFLARE_API_TOKEN is not set (GitHub: Settings > Secrets and variables > Actions).")
    if not os.path.isfile(os.path.join(SITE_DIR, "index.html")):
        sys.exit(f"{SITE_DIR}/index.html not found. Run this from the repo root.")
    try:
        zone, account = find_zone()
        target = ensure_project(account)
        upload(account)
        ensure_domains(account, zone, target)
    except ApiError as error:
        sys.exit(str(error))
    except subprocess.CalledProcessError as error:
        sys.exit(f"The upload failed (wrangler exited {error.returncode}); its output is above.")
    print(f"Deployed: https://{DOMAIN} (also https://{target})")


if __name__ == "__main__":
    main()
