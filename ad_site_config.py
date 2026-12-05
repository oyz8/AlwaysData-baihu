#!/usr/bin/env python3
"""AlwaysData 后台网页表单配置（无 API Key 时的兜底路径）。

用后台邮箱+密码登录 admin.alwaysdata.com，找到目标站点，
把 Type 改为 User program 并填 Command / Working directory 后提交。
表单字段名按 name 属性启发式匹配，不写死某一版后台的字段名。
凭据只从环境变量 AD_ADMIN_EMAIL / AD_ADMIN_PASSWORD 读取，不落盘。
"""
import argparse
import http.cookiejar
import os
import re
import sys
import urllib.parse
import urllib.request
from html.parser import HTMLParser

BASE = "https://admin.alwaysdata.com"


class FormParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.forms = []
        self._form = None
        self._select = None
        self._option = None

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "form":
            self._form = {"action": a.get("action", ""), "method": a.get("method", "get").lower(), "fields": {}}
            self.forms.append(self._form)
        elif self._form is not None and tag == "input" and a.get("name"):
            if a.get("type", "text").lower() not in ("submit", "button", "file"):
                self._form["fields"][a["name"]] = a.get("value", "")
        elif self._form is not None and tag == "textarea" and a.get("name"):
            self._form["fields"][a["name"]] = ""
        elif self._form is not None and tag == "select" and a.get("name"):
            self._select = {"name": a["name"], "options": []}
            self._form["fields"][a["name"]] = ""
        elif self._select is not None and tag == "option":
            self._option = {"value": a.get("value", ""), "text": "", "selected": "selected" in a}

    def handle_data(self, data):
        if self._option is not None:
            self._option["text"] += data

    def handle_endtag(self, tag):
        if tag == "option" and self._select is not None and self._option is not None:
            self._select["options"].append(self._option)
            if self._option["selected"]:
                self._form["fields"][self._select["name"]] = self._option["value"]
            self._option = None
        elif tag == "select":
            if self._select is not None:
                self._form.setdefault("selects", {})[self._select["name"]] = self._select["options"]
            self._select = None
        elif tag == "form":
            self._form = None


def parse_forms(html):
    p = FormParser()
    p.feed(html)
    return p.forms


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--account", required=True)
    ap.add_argument("--site-address", required=True)
    ap.add_argument("--command", required=True)
    ap.add_argument("--working-directory", required=True)
    ap.add_argument("--dry-run", action="store_true", help="只登录并打印表单字段名与将提交的值，不真正提交")
    args = ap.parse_args()

    email = os.environ.get("AD_ADMIN_EMAIL", "")
    password = os.environ.get("AD_ADMIN_PASSWORD", "")
    if not email or not password:
        print("[ERROR] 缺少 AD_ADMIN_EMAIL / AD_ADMIN_PASSWORD", file=sys.stderr)
        return 1

    cj = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cj))
    opener.addheaders = [("User-Agent", "Mozilla/5.0 (baihu-install)"), ("Referer", BASE + "/login/")]

    def fetch(url, data=None):
        req = urllib.request.Request(url, data=data)
        with opener.open(req, timeout=30) as r:
            return r.geturl(), r.read().decode("utf-8", "replace")

    # 登录
    _, html = fetch(BASE + "/login/")
    forms = parse_forms(html)
    login_form = next((f for f in forms if any("pass" in k.lower() for k in f["fields"])), None)
    if login_form is None:
        print("[ERROR] 未找到登录表单", file=sys.stderr)
        return 1
    fields = dict(login_form["fields"])
    for k in fields:
        lk = k.lower()
        if "pass" in lk:
            fields[k] = password
        elif "user" in lk or "email" in lk or "login" in lk:
            fields[k] = email
    action = urllib.parse.urljoin(BASE + "/login/", login_form["action"] or "/login/")
    final_url, html = fetch(action, urllib.parse.urlencode(fields).encode())
    if "/login" in final_url:
        print("[ERROR] 登录失败（仍停留在登录页）", file=sys.stderr)
        return 1
    print("[OK] 后台登录成功")

    # 找站点 ID
    _, html = fetch(BASE + "/site/")
    site_id = None
    for m in re.finditer(r'href="/site/(\d+)/"[^>]*>(.*?)</a>', html, re.S):
        if args.site_address in re.sub(r"<[^>]+>", "", m.group(2)) or args.site_address in html[max(0, m.start() - 200):m.end() + 200]:
            site_id = m.group(1)
            break
    if site_id is None:
        ids = re.findall(r'href="/site/(\d+)/"', html)
        if len(set(ids)) == 1:
            site_id = ids[0]
    if site_id is None:
        print("[ERROR] 未找到目标站点", file=sys.stderr)
        return 1
    print(f"[OK] 站点 ID: {site_id}")

    # 编辑表单
    edit_url = f"{BASE}/site/{site_id}/"
    _, html = fetch(edit_url)
    forms = parse_forms(html)
    form = next((f for f in forms if any("command" in k.lower() for k in f["fields"])), forms[0] if forms else None)
    if form is None:
        print("[ERROR] 未找到站点编辑表单", file=sys.stderr)
        return 1
    fields = dict(form["fields"])
    selects = form.get("selects", {})
    if args.dry_run:
        print("[DRY-RUN] 编辑表单 action:", form["action"] or edit_url, "method:", form["method"])
        print("[DRY-RUN] 全部字段名:", sorted(fields.keys()))
        for name, opts in selects.items():
            print(f"[DRY-RUN] select {name}:", [(o["value"], o["text"].strip(), o["selected"]) for o in opts])
        print("[DRY-RUN] 当前字段值:", {k: v for k, v in fields.items() if "csrf" not in k.lower() and "token" not in k.lower()})
        print("[DRY-RUN] 未提交任何修改")
        return 0
    if not any("command" in k.lower() for k in fields):
        print("[ERROR] 表单里没有 command 字段（可能需 JS 切换 Type 后才出现），中止提交以免改坏站点", file=sys.stderr)
        return 1
    for k in list(fields):
        lk = k.lower()
        if lk == "type" or lk.endswith("_type"):
            # 找文本为 User program 的选项值
            for opt in selects.get(k, []):
                if "user program" in opt["text"].lower():
                    fields[k] = opt["value"]
                    break
            else:
                fields[k] = "user_program"
        elif "command" in lk:
            fields[k] = args.command
        elif "working" in lk or lk in ("directory", "working_directory"):
            fields[k] = args.working_directory
    action = urllib.parse.urljoin(edit_url, form["action"] or edit_url)
    opener.addheaders = [("User-Agent", "Mozilla/5.0 (baihu-install)"), ("Referer", edit_url)]
    final_url, html = fetch(action, urllib.parse.urlencode(fields).encode())
    if "error" in html.lower() and "user program" not in html.lower():
        print("[WARN] 提交后页面含 error 字样，请人工复核站点配置", file=sys.stderr)

    # 复核：重新打开编辑页确认 Type
    _, html = fetch(edit_url)
    forms = parse_forms(html)
    ok = False
    for f in forms:
        for k, v in f["fields"].items():
            if (k.lower() == "type" or k.lower().endswith("_type")) and v in ("user_program", "user program"):
                ok = True
    if not ok:
        print("[ERROR] 复核未确认 Type=User program", file=sys.stderr)
        return 1
    print("[OK] 站点已改为 User program（请在后台点 Restart，或等 API 路径重启）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
