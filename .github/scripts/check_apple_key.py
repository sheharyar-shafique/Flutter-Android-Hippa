"""Checks the App Store Connect API key before the (slow) iOS build.

xcodebuild only says "No Account for Team" when the key is not accepted,
which does not say why. This asks Apple's API directly and prints the real
reason. It also tidies the secrets (stray spaces / line breaks from pasting)
and hands the clean values to the later steps.

The repository is public, so this prints no identifiers: only yes/no facts.
"""

import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt  # PyJWT

BUNDLE_ID = "com.pronoteai.app"


def fail(message):
    print(f"::error::{message}")
    sys.exit(1)


def clean(name):
    raw = os.environ.get(name, "")
    value = raw.strip()
    if not value:
        fail(f"The secret {name} is empty. Add it under Settings > Secrets and variables > Actions.")
    if value != raw:
        print(f"note: {name} had extra spaces or line breaks around it; they were removed.")
    return value


key_id = clean("APPSTORE_API_KEY_ID")
issuer_id = clean("APPSTORE_API_ISSUER_ID")
team_id = clean("APPLE_TEAM_ID")
p8 = clean("APPSTORE_API_KEY_P8").replace("\r", "")

problems = []
if not re.fullmatch(r"[A-Z0-9]{10}", key_id):
    problems.append(
        "APPSTORE_API_KEY_ID should be exactly 10 capital letters/digits (the Key ID column). "
        f"The saved value has {len(key_id)} characters."
    )
if not re.fullmatch(r"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", issuer_id):
    problems.append(
        "APPSTORE_API_ISSUER_ID should look like xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx "
        f"(the Issuer ID above the keys list). The saved value has {len(issuer_id)} characters."
    )
if not re.fullmatch(r"[A-Z0-9]{10}", team_id):
    problems.append(
        "APPLE_TEAM_ID should be exactly 10 capital letters/digits. "
        f"The saved value has {len(team_id)} characters."
    )
if "BEGIN PRIVATE KEY" not in p8 or "END PRIVATE KEY" not in p8:
    problems.append(
        "APPSTORE_API_KEY_P8 should be the whole .p8 file, including the "
        "BEGIN PRIVATE KEY and END PRIVATE KEY lines."
    )
if problems:
    for p in problems:
        print(f"::error::{p}")
    sys.exit(1)

# Rebuild the key with clean line breaks (pasting can join or pad the lines).
body = re.sub(r"-----[A-Z ]+-----", "", p8)
body = re.sub(r"\s+", "", body)
p8 = "-----BEGIN PRIVATE KEY-----\n"
p8 += "\n".join(body[i:i + 64] for i in range(0, len(body), 64))
p8 += "\n-----END PRIVATE KEY-----\n"

now = int(time.time())
try:
    token = jwt.encode(
        {"iss": issuer_id, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
        p8,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )
except Exception as exc:  # malformed key
    fail(f"APPSTORE_API_KEY_P8 is not a valid .p8 key ({type(exc).__name__}). Paste the file's whole text again.")


def get(path, params):
    """Returns (status, payload). Status 0 means Apple could not be reached."""
    url = "https://api.appstoreconnect.apple.com" + path + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
    for attempt in range(1, 5):
        try:
            with urllib.request.urlopen(req, timeout=45) as resp:
                return resp.status, json.load(resp)
        except urllib.error.HTTPError as err:
            if err.code >= 500 and attempt < 4:
                time.sleep(10 * attempt)
                continue
            try:
                return err.code, json.load(err)
            except Exception:
                return err.code, {}
        except Exception as exc:  # timeout, DNS, connection reset
            print(f"note: Apple's API did not answer (attempt {attempt} of 4: {type(exc).__name__}).")
            time.sleep(10 * attempt)
    return 0, {}


def hand_over():
    """Gives the cleaned values to the later steps."""
    key_dir = os.path.join(os.environ["RUNNER_TEMP"], "keys")
    os.makedirs(key_dir, exist_ok=True)
    key_path = os.path.join(key_dir, f"AuthKey_{key_id}.p8")
    with open(key_path, "w", newline="\n") as fh:
        fh.write(p8)
    os.chmod(key_path, 0o600)
    for value in (key_id, issuer_id, team_id):
        print(f"::add-mask::{value}")
    with open(os.environ["GITHUB_ENV"], "a") as fh:
        fh.write(f"ASC_KEY_ID={key_id}\nASC_ISSUER_ID={issuer_id}\nASC_TEAM_ID={team_id}\nASC_KEY_PATH={key_path}\n")


def details(payload):
    return " | ".join(
        f"{e.get('code', '')}: {e.get('detail') or e.get('title') or ''}"
        for e in payload.get("errors", [])
    ) or "(no details from Apple)"


status, data = get("/v1/bundleIds", {"limit": 200, "fields[bundleIds]": "identifier,seedId"})
if status == 0:
    # A slow network must not stop the build: the key's format is fine, so
    # carry on and let Xcode be the judge.
    print("::warning::Apple's API could not be reached, so the key was not checked this time. Continuing with the build.")
    hand_over()
    sys.exit(0)
if status == 401:
    fail(
        "Apple rejected the API key (401). The Key ID, Issuer ID and .p8 file do not belong "
        "together, the key was revoked, or it is an Individual key instead of a Team key. "
        "Create the key under Users and Access > Integrations > App Store Connect API > Team Keys. "
        f"Apple said: {details(data)}"
    )
if status == 403:
    fail(
        "Apple accepted the key but refused access (403). Usually the Account Holder has to accept "
        "an updated agreement at developer.apple.com/account or App Store Connect, or the key's "
        f"role is too low (it must be Admin). Apple said: {details(data)}"
    )
if status != 200:
    fail(f"Unexpected answer from Apple ({status}): {details(data)}")

print("OK: Apple accepted the API key.")
ids = data.get("data", [])
seeds = {b["attributes"].get("seedId") for b in ids if b["attributes"].get("seedId")}
if seeds and team_id not in seeds:
    fail(
        "APPLE_TEAM_ID does not match the team this API key belongs to. Copy the Team ID again "
        "from developer.apple.com/account > Membership details."
    )
if seeds:
    print("OK: APPLE_TEAM_ID matches the key's team.")
else:
    print("note: the team has no App IDs yet, so APPLE_TEAM_ID could not be cross-checked.")

registered = any(b["attributes"].get("identifier") == BUNDLE_ID for b in ids)
print(f"App ID {BUNDLE_ID} registered: {'yes' if registered else 'no (Xcode will try to register it)'}")

status, data = get("/v1/apps", {"filter[bundleId]": BUNDLE_ID, "fields[apps]": "bundleId"})
if status == 200:
    exists = bool(data.get("data"))
    print(f"App created in App Store Connect: {'yes' if exists else 'NO - create it before the upload step can work'}")
    if not exists:
        print(
            "::warning::The app does not exist in App Store Connect yet (Apps > + > New App, "
            f"bundle ID {BUNDLE_ID}). Signing can still be tested, but the upload will fail."
        )
else:
    print(f"note: could not check the app record ({status}): {details(data)}")

hand_over()
