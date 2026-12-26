#!/usr/bin/env python3
"""App Store Connect API 最小客户端（标准库 + 可选 cryptography）。

子命令:
  app-id              --bundle-id X
  latest-build-number --bundle-id X
  find-build          --bundle-id X --version V --build B [--wait 900]
  ensure-group        --bundle-id X --group NAME [--public-link]
  add-build           --bundle-id X --group NAME --version V --build B [--wait 900]
  group-builds        --bundle-id X --group NAME
  project-build-number --project-dir DIR --scheme NAME

鉴权: 用 ASC API 私钥(.p8) 生成 ES256 JWT，换取 bearer token。
"""

import argparse
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"


def b64u(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def _der_to_raw(der: bytes) -> bytes:
    """ECDSA DER 签名 -> JWT 需要的 r||s 原始格式。"""
    if len(der) < 8 or der[0] != 0x30:
        raise ValueError("非预期的 ECDSA DER 签名")
    idx = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)

    def read_int(i):
        if der[i] != 0x02:
            raise ValueError("非预期的 ASN.1 INTEGER")
        length = der[i + 1]
        val = der[i + 2:i + 2 + length]
        return int.from_bytes(val, "big"), i + 2 + length

    r, idx = read_int(idx)
    s, _ = read_int(idx)
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


def _sign_with_cryptography(pem: bytes, data: bytes) -> bytes:
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec, utils

    key = serialization.load_pem_private_key(pem, password=None)
    der = key.sign(data, ec.ECDSA(hashes.SHA256()))
    r, s = utils.decode_dss_signature(der)
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


def _sign_with_openssl(pem: bytes, data: bytes) -> bytes:
    with tempfile.TemporaryDirectory() as td:
        key_path = os.path.join(td, "key.pem")
        data_path = os.path.join(td, "data.bin")
        sig_path = os.path.join(td, "sig.der")
        with open(key_path, "wb") as fh:
            fh.write(pem)
        with open(data_path, "wb") as fh:
            fh.write(data)
        subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", key_path, "-out", sig_path, data_path],
            check=True,
        )
        with open(sig_path, "rb") as fh:
            return _der_to_raw(fh.read())


def sign_es256(pem: bytes, data: bytes) -> bytes:
    try:
        return _sign_with_cryptography(pem, data)
    except ImportError:
        return _sign_with_openssl(pem, data)


def make_jwt(key_path: str, key_id: str, issuer_id: str, ttl: int = 900) -> str:
    with open(key_path, "rb") as fh:
        pem = fh.read()
    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {
        "iss": issuer_id,
        "iat": now,
        "exp": now + ttl,
        "aud": "appstoreconnect-v1",
    }
    signing_input = "{}.{}".format(
        b64u(json.dumps(header, separators=(",", ":")).encode()),
        b64u(json.dumps(payload, separators=(",", ":")).encode()),
    ).encode()
    signature = sign_es256(pem, signing_input)
    return "{}.{}".format(signing_input.decode(), b64u(signature))


class ApiError(RuntimeError):
    pass


def api_request(method: str, path: str, token: str, body=None, query=None):
    url = API + path
    if query:
        url = url + "?" + urllib.parse.urlencode(query)
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", "Bearer " + token)
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=90) as resp:
            raw = resp.read().decode("utf-8", "replace")
            return json.loads(raw) if raw.strip() else {}
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", "replace")
        raise ApiError("{} {} -> HTTP {} {}".format(method, path, exc.code, detail[:1200]))
    except urllib.error.URLError as exc:
        raise ApiError("{} {} -> 网络错误: {}".format(method, path, exc))


_TOKEN_CACHE = {"value": None, "expires_at": 0}


def get_token(key_path: str, key_id: str, issuer_id: str) -> str:
    """现代 App Store Connect API 直接用 JWT 作 Bearer token，
    不再走 /v1/oauth/token 换票（该接口对 API Key 已不适用）。"""
    now = time.time()
    if _TOKEN_CACHE["value"] and now < _TOKEN_CACHE["expires_at"] - 60:
        return _TOKEN_CACHE["value"]
    token = make_jwt(key_path, key_id, issuer_id)
    _TOKEN_CACHE["value"] = token
    _TOKEN_CACHE["expires_at"] = now + 600
    return token


def app_id_for_bundle(token: str, bundle_id: str) -> str:
    resp = api_request("GET", "/v1/apps", token,
                       query={"filter[bundleId]": bundle_id, "limit": 10})
    data = resp.get("data") or []
    if not data:
        raise ApiError(
            "App Store Connect 里找不到 bundle id = {} 的 App 记录。"
            "先在 App Store Connect 创建 App 记录，bundle id 必须完全一致。".format(bundle_id)
        )
    return data[0]["id"]


def latest_build_number(token: str, bundle_id: str) -> int:
    app_id = app_id_for_bundle(token, bundle_id)
    resp = api_request("GET", "/v1/builds", token,
                       query={"filter[app]": app_id, "limit": 200, "sort": "-version"})
    numbers = []
    for item in resp.get("data") or []:
        raw = (item.get("attributes") or {}).get("version")
        if raw and str(raw).isdigit():
            numbers.append(int(raw))
    return max(numbers) if numbers else 0


def _build_index(resp):
    pr_versions = {}
    for item in resp.get("included") or []:
        if item.get("type") in ("preReleaseVersion", "preReleaseVersions"):
            pr_versions[item["id"]] = (item.get("attributes") or {}).get("version")
    index = {}
    for item in resp.get("data") or []:
        rel = ((item.get("relationships") or {}).get("preReleaseVersion") or {}).get("data")
        if isinstance(rel, list):
            rel_id = rel[0].get("id") if rel else None
        elif isinstance(rel, dict):
            rel_id = rel.get("id")
        else:
            rel_id = None
        pr_version = pr_versions.get(rel_id) if rel_id else None
        attrs = item.get("attributes") or {}
        index[item["id"]] = {
            "id": item["id"],
            "build_number": attrs.get("version"),
            "marketing_version": pr_version,
            "processing_state": attrs.get("processingState"),
            "expired": attrs.get("expired"),
        }
    return index


def find_build(token: str, bundle_id: str, marketing_version: str, build_number: str, wait: int = 0):
    app_id = app_id_for_bundle(token, bundle_id)
    deadline = time.time() + max(wait, 0)
    while True:
        resp = api_request("GET", "/v1/builds", token,
                           query={"filter[app]": app_id, "include": "preReleaseVersion",
                                  "limit": 200, "sort": "-version"})
        for meta in _build_index(resp).values():
            if str(meta["build_number"]) == str(build_number) and \
                    str(meta["marketing_version"]) == str(marketing_version):
                return meta
        if time.time() >= deadline:
            return None
        print("等待 App Store Connect 处理新构建 ...", file=sys.stderr, flush=True)
        time.sleep(20)


def ensure_group(token: str, bundle_id: str, group_name: str, public_link: bool = False):
    app_id = app_id_for_bundle(token, bundle_id)
    resp = api_request("GET", "/v1/betaGroups", token,
                       query={"filter[app]": app_id, "filter[name]": group_name, "limit": 20})
    data = resp.get("data") or []
    if data:
        return data[0]["id"]

    body = {
        "data": {
            "type": "betaGroups",
            "attributes": {"name": group_name, "publicLinkEnabled": bool(public_link)},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
        }
    }
    try:
        created = api_request("POST", "/v1/betaGroups", token, body=body)
    except ApiError:
        body["data"]["attributes"] = {"name": group_name}
        created = api_request("POST", "/v1/betaGroups", token, body=body)
    return created["data"]["id"]


def group_attributes(token: str, group_id: str) -> dict:
    resp = api_request("GET", "/v1/betaGroups/{}".format(group_id), token)
    return (resp.get("data") or {}).get("attributes") or {}


def add_build_to_group(token: str, group_id: str, build_id: str) -> dict:
    """把构建加入 TestFlight 群组。

    两个坑：
    1) 内部群组要走 POST /v1/builds/{id}/relationships/betaGroups；
       旧的 POST /v1/betaGroups/{id}/relationships/builds 对内部群组会报
       422 "Builds cannot be assigned to this internal group"。
    2) 群组开了「访问所有构建」(hasAccessToAllBuilds) 时，新构建本来就自动进组，
       再手动指定会报 422 "Cannot add internal group to a build"，这种情况直接跳过。
    """
    attrs = group_attributes(token, group_id)
    name = attrs.get("name")
    if attrs.get("hasAccessToAllBuilds"):
        return {"skipped": "群组「{}」已开启访问所有构建，新构建自动进组".format(name),
                "group": name, "hasAccessToAllBuilds": True}
    body = {"data": [{"type": "betaGroups", "id": group_id}]}
    try:
        api_request("POST", "/v1/builds/{}/relationships/betaGroups".format(build_id),
                    token, body=body)
    except ApiError:
        api_request("POST", "/v1/betaGroups/{}/relationships/builds".format(group_id),
                    token, body={"data": [{"type": "builds", "id": build_id}]})
    return {"added": True, "group": name}


def group_builds(token: str, group_id: str):
    resp = api_request("GET", "/v1/betaGroups/{}/builds".format(group_id),
                        token, query={"limit": 50})
    out = []
    for item in resp.get("data") or []:
        attrs = item.get("attributes") or {}
        out.append({
            "id": item["id"],
            "internalState": attrs.get("internalState"),
            "externalState": attrs.get("externalState"),
            "build_number": attrs.get("version"),
        })
    return out


def submit_beta_review(token: str, build_id: str, wait: int = 0):
    """把构建提交 Beta App Review（外部测试组可用前提）。

    坑：资源名是 betaAppReviewSubmissions，不是 betaReviewSubmissions——
    用错名字会拿到 PATH_ERROR "does not match a defined resource type"。
    提交后构建的审核状态在 /v1/betaAppReviewSubmissions/{id} 的
    attributes.betaReviewState，状态流转 WAITING_FOR_REVIEW -> APPROVED。
    """
    sub_id = None
    try:
        link = api_request("GET", "/v1/builds/{}/relationships/betaAppReviewSubmission".format(build_id), token)
        data = link.get("data")
        if data:
            sub_id = data.get("id")
    except ApiError:
        sub_id = None

    if not sub_id:
        body = {"data": {"type": "betaAppReviewSubmissions",
                         "relationships": {"build": {"data": {"type": "builds", "id": build_id}}}}}
        created = api_request("POST", "/v1/betaAppReviewSubmissions", token, body=body)
        sub_id = created["data"]["id"]
        state = (created.get("data", {}).get("attributes") or {}).get("betaReviewState")
    else:
        state = None

    deadline = time.time() + max(0, wait)
    while True:
        if state is None:
            resp = api_request("GET", "/v1/betaAppReviewSubmissions/{}".format(sub_id), token)
            attrs = resp.get("data", {}).get("attributes") or {}
            state = attrs.get("betaReviewState")
            submitted = attrs.get("submittedDate")
        else:
            submitted = None
        if state in ("APPROVED", "REJECTED") or time.time() >= deadline:
            return {"submission_id": sub_id, "betaReviewState": state, "submittedDate": submitted}
        print("等待 Beta App Review 审核 ...", file=sys.stderr, flush=True)
        time.sleep(20)


def project_build_number(project_dir: str, scheme: str) -> int:
    """从 Xcode 工程里读 CURRENT_PROJECT_VERSION（读不到返回 0）。"""
    import glob
    import re

    best = 0
    for proj in glob.glob(os.path.join(project_dir, "*.xcodeproj")):
        pbx = os.path.join(proj, "project.pbxproj")
        if not os.path.isfile(pbx):
            continue
        try:
            with open(pbx, "r", encoding="utf-8", errors="replace") as fh:
                content = fh.read()
        except OSError:
            continue
        for m in re.finditer(r"CURRENT_PROJECT_VERSION\s*=\s*([0-9]+)\s*;", content):
            best = max(best, int(m.group(1)))
        for m in re.finditer(r"CURRENT_PROJECT_VERSION\s*=\s*([0-9.]+)", content):
            head = m.group(1).split(".")[0]
            if head.isdigit():
                best = max(best, int(head))
    return best


def main():
    parser = argparse.ArgumentParser(description="App Store Connect API 最小客户端")
    parser.add_argument("--key", default=os.environ.get("ASC_KEY_PATH", ""))
    parser.add_argument("--key-id", default=os.environ.get("ASC_KEY_ID", ""))
    parser.add_argument("--issuer-id", default=os.environ.get("ASC_ISSUER_ID", ""))
    sub = parser.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("app-id")
    p.add_argument("--bundle-id", required=True)

    p = sub.add_parser("latest-build-number")
    p.add_argument("--bundle-id", required=True)

    p = sub.add_parser("find-build")
    p.add_argument("--bundle-id", required=True)
    p.add_argument("--version", required=True)
    p.add_argument("--build", required=True)
    p.add_argument("--wait", type=int, default=0)

    p = sub.add_parser("ensure-group")
    p.add_argument("--bundle-id", required=True)
    p.add_argument("--group", required=True)
    p.add_argument("--public-link", action="store_true")

    p = sub.add_parser("add-build")
    p.add_argument("--bundle-id", required=True)
    p.add_argument("--group", required=True)
    p.add_argument("--version", required=True)
    p.add_argument("--build", required=True)
    p.add_argument("--wait", type=int, default=0)
    p.add_argument("--public-link", action="store_true")

    p = sub.add_parser("group-builds")
    p.add_argument("--bundle-id", required=True)
    p.add_argument("--group", required=True)

    p = sub.add_parser("beta-review")
    p.add_argument("--bundle-id", required=True)
    p.add_argument("--version", required=True)
    p.add_argument("--build", required=True)
    p.add_argument("--wait", type=int, default=0)

    p = sub.add_parser("project-build-number")
    p.add_argument("--project-dir", required=True)
    p.add_argument("--scheme", required=True)

    args = parser.parse_args()

    if args.cmd == "project-build-number":
        print(project_build_number(args.project_dir, args.scheme))
        return

    if not args.key or not args.key_id or not args.issuer_id:
        raise SystemExit("缺少 ASC 鉴权信息（--key / --key-id / --issuer-id 或环境变量）")

    token = get_token(args.key, args.key_id, args.issuer_id)

    if args.cmd == "app-id":
        print(app_id_for_bundle(token, args.bundle_id))
    elif args.cmd == "latest-build-number":
        print(latest_build_number(token, args.bundle_id))
    elif args.cmd == "find-build":
        meta = find_build(token, args.bundle_id, args.version, args.build, args.wait)
        print(json.dumps(meta, ensure_ascii=False) if meta else "{}")
    elif args.cmd == "ensure-group":
        print(ensure_group(token, args.bundle_id, args.group, args.public_link))
    elif args.cmd == "add-build":
        meta = find_build(token, args.bundle_id, args.version, args.build, args.wait)
        if not meta:
            raise SystemExit("在 App Store Connect 里没找到该构建（版本 {} / 构建号 {}）".format(
                args.version, args.build))
        group_id = ensure_group(token, args.bundle_id, args.group, args.public_link)
        outcome = add_build_to_group(token, group_id, meta["id"])
        print(json.dumps({"build": meta, "betaGroupId": group_id, "group": outcome},
                         ensure_ascii=False))
    elif args.cmd == "group-builds":
        group_id = ensure_group(token, args.bundle_id, args.group)
        print(json.dumps(group_builds(token, group_id), ensure_ascii=False, indent=2))
    elif args.cmd == "beta-review":
        meta = find_build(token, args.bundle_id, args.version, args.build, args.wait)
        if not meta:
            raise SystemExit("在 App Store Connect 里没找到该构建（版本 {} / 构建号 {}）".format(
                args.version, args.build))
        review = submit_beta_review(token, meta["id"], args.wait)
        print(json.dumps({"build": meta, "betaReview": review}, ensure_ascii=False))


if __name__ == "__main__":
    try:
        main()
    except ApiError as exc:
        print("[asc] " + str(exc), file=sys.stderr)
        sys.exit(1)
