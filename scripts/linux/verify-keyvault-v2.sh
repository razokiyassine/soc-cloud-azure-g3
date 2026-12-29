#!/usr/bin/env bash
# Only on TEST. Never print tokens, secret values, or raw error bodies.
set -Eeuo pipefail
[[ "$(hostname -s)" == soc-test ]] || { echo 'TEST VM only.'; exit 1; }
python3 - "$@" <<'PY'
import json
import re
import secrets
import sys
import urllib.error
import urllib.parse
import urllib.request

def main():
    if len(sys.argv) != 5:
        raise ValueError("arguments")
    vault, operator_id, reader_id, run = sys.argv[1:]
    uuid = r"[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}"
    if not re.fullmatch(r"kv-socg3-v2-[0-9a-f]{8}", vault) or not re.fullmatch(r"[0-9a-f]{16}", run):
        raise ValueError("lab scope")
    if not all(re.fullmatch(uuid, x) for x in (operator_id, reader_id)) or operator_id == reader_id:
        raise ValueError("identity selectors")

    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, req, fp, code, msg, headers, newurl):
            return None

    client = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    def token(client_id=None):
        query = {"api-version": "2018-02-01", "resource": "https://vault.azure.net"}
        if client_id:
            query["client_id"] = client_id
        url = "http://169.254.169.254/metadata/identity/oauth2/token?" + urllib.parse.urlencode(query)
        with client.open(urllib.request.Request(url, headers={"Metadata": "true"}), timeout=15) as response:
            return json.load(response)["access_token"]

    operator, reader, system = token(operator_id), token(reader_id), token()
    if len({operator, reader, system}) != 3:
        raise ValueError("identity token uniqueness")
    print("Three distinct managed identity tokens obtained; values not displayed.")
    base = "https://" + vault + ".vault.azure.net"
    name = "soc-v2-proof-" + run
    def request(access, method, path, value=None):
        headers = {"Authorization": "Bearer " + access, "Content-Type": "application/json"}
        data = None if value is None else json.dumps({"value": value}).encode()
        req = urllib.request.Request(base + "/secrets/" + path + "?api-version=7.4",
                                     data=data, headers=headers, method=method)
        try:
            with client.open(req, timeout=25) as response:
                return response.status, json.load(response), ""
        except urllib.error.HTTPError as exc:
            try:
                error = json.load(exc).get("error", {})
                inner = error.get("innererror") or error.get("innerError") or {}
                code = inner.get("code") or error.get("code") or "unknown"
            except (ValueError, AttributeError):
                code = "unknown"
            # Restrict printed diagnostic to identifier characters.
            if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", str(code)):
                code = "unknown"
            return exc.code, {}, code

    def check(label, result, expected, predicate=lambda _: True, code=None):
        status, body, err = result
        ok = status == expected and (code is None or err == code) and predicate(body)
        print(f"{label}: HTTP {status} expected {expected}" + (f" [{err}]" if err else "") +
              (" - PASS" if ok else " - FAIL"), flush=True)
        if not ok:
            raise ValueError("check failed")
        return body

    # Never overwrite a pre-existing test object.
    check("Unique test secret absent", request(operator, "GET", name), 404, code="SecretNotFound")
    value1, value2 = secrets.token_urlsafe(32), secrets.token_urlsafe(32)
    first = check("Operator creates version 1", request(operator, "PUT", name, value1), 200,
                  lambda b: b.get("value") == value1 and bool(b.get("id")))
    check("Reader reads version 1", request(reader, "GET", name), 200,
          lambda b: b.get("value") == value1 and b.get("id") == first["id"])
    second = check("Operator rotates to version 2", request(operator, "PUT", name, value2), 200,
                   lambda b: b.get("value") == value2 and bool(b.get("id")) and b["id"] != first["id"])
    check("Reader reads latest rotated version", request(reader, "GET", name), 200,
          lambda b: b.get("value") == value2 and b.get("id") == second["id"])
    version = first["id"].rsplit("/", 1)[-1]
    if not re.fullmatch(r"[0-9a-fA-F]{32}", version):
        raise ValueError("version")
    check("Reader reads previous version", request(reader, "GET", name + "/" + version), 200,
          lambda b: b.get("value") == value1)
    # A new disposable name avoids overwrite even if the write is unexpectedly allowed.
    check("Reader cannot create secret", request(reader, "PUT", name + "-denied", secrets.token_urlsafe(32)),
          403, code="ForbiddenByRbac")
    check("TEST system identity cannot read secret", request(system, "GET", name),
          403, code="ForbiddenByRbac")
    print("KEYVAULT_V2_VALIDATION=PASS | synthetic secret with two versions retained for proof; no values displayed.")

try:
    main()
except Exception as exc:
    print("KEYVAULT_V2_VALIDATION=FAIL | check or transport error: " + type(exc).__name__, file=sys.stderr)
    sys.exit(1)
PY
