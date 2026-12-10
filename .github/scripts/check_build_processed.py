"""After the upload: waits for Apple to finish processing the build.

Apple can accept an upload and then discard the build a few minutes later
(for example for a missing permission text). It only says so by email, so
this asks the API and puts the result in the workflow log.
"""

import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt  # PyJWT

BUNDLE_ID = "com.pronoteai.app"
WAIT_SECONDS = 20 * 60

key_id = os.environ["ASC_KEY_ID"]
issuer_id = os.environ["ASC_ISSUER_ID"]
build_number = os.environ["BUILD_NUMBER"]
with open(os.environ["ASC_KEY_PATH"]) as fh:
    p8 = fh.read()


def get(path, params):
    now = int(time.time())
    token = jwt.encode(
        {"iss": issuer_id, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
        p8, algorithm="ES256", headers={"kid": key_id, "typ": "JWT"},
    )
    url = "https://api.appstoreconnect.apple.com" + path + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            return resp.status, json.load(resp)
    except urllib.error.HTTPError as err:
        return err.code, {}
    except Exception:
        return 0, {}


status, data = get("/v1/apps", {"filter[bundleId]": BUNDLE_ID, "fields[apps]": "bundleId"})
apps = data.get("data", []) if status == 200 else []
if not apps:
    print("::warning::Could not look up the app in App Store Connect, so the build's processing was not checked.")
    sys.exit(0)
app_id = apps[0]["id"]

deadline = time.time() + WAIT_SECONDS
state = None
while time.time() < deadline:
    status, data = get("/v1/builds", {
        "filter[app]": app_id,
        "filter[version]": build_number,
        "fields[builds]": "version,processingState",
    })
    builds = data.get("data", []) if status == 200 else []
    state = builds[0]["attributes"].get("processingState") if builds else None
    print(f"build {build_number}: {state or 'not listed yet'}")
    if state == "VALID":
        print(f"OK: Apple finished processing build {build_number}. It can now be selected in App Store Connect.")
        sys.exit(0)
    if state in ("INVALID", "FAILED"):
        print(f"::error::Apple rejected build {build_number} after upload ({state}). "
              "The reason is in the email Apple sent to the team's admins (subject starts with 'App Store Connect').")
        sys.exit(1)
    time.sleep(60)

if state is None:
    print(f"::error::Build {build_number} never appeared in App Store Connect. Apple usually discards a build "
          "like this for a problem in the app bundle and explains it by email (subject starts with 'App Store Connect').")
    sys.exit(1)
print(f"::warning::Build {build_number} is still {state} after {WAIT_SECONDS // 60} minutes. Check App Store Connect later.")
