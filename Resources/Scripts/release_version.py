#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""一次性发版：算出「下一个版本号」，并在构建前把它写进仓库的三处副本.

## 为什么需要它（owner 2026-12-05 定的发版规则）

旧链路要求「先手工改号 → push → 手动跑一次验证构建 → 再打 tag 复用产物」，
等于每个版本至少一次全量编译 + 一次人工往返，而且**顺序错一步就白跑一次**
（见本仓 docs/releasing.md §3b 的踩坑记录）。新规则：

    ① 触发一次构建（workflow_dispatch，`release` 输入默认 true）—— **这一次跑完全部流程**：
       算版本号 → 写工作区 → 编译 → 打包 → 提交版本号 → 打 tag → 发 Release
    ② 构建过  ⇒ 上面每一步一次跑完，人不用再操作
       构建错  ⇒ 不提交、不打 tag ── 仓库里还是旧版本号 ⇒ 再触发一次，自动复用同一个号，
                 一直复用到某一次构建真的过了为止

「失败复用当前版本号」不是额外的分支判断，而是**不落盘**这个设计的自然结果：
构建失败时 runner 连同工作区一起销毁，远端仓库从未被改动过。于是 `resolve`
下次跑出来的结论必然还是同一个号 —— 不需要记住「上次失败过」。

## 版本号怎么算（resolve）

    proj  = project.yml 顶层 MARKETING_VERSION
    build = project.yml 顶层 CURRENT_PROJECT_VERSION
    tags  = 远端已有的 v* tag（用 `git ls-remote` 读，不依赖本地 tag 是否 fetch 过）

    cand  = proj
    while v<cand> 在远端 tags 里:          # 这个号发出去了 → 补丁号 +1，再看下一个
        cand = cand 补丁号 +1
    build = proj_build + 跳的次数
    跳了 0 次 ⇒ 复用（沿用 proj 的版本号与构建号）

⚠️ 起点必须是 proj，**不能**取 max(tags)：本仓远端同时存在 v0.3.x 与 v1.1.x 两条
tag 线（v1.1.x 属更早的命名期），取 max 会把 0.3.891 直接推到 1.1.114，版本线断掉。

判据只有「号用掉没有」，不看分支状态、不看 run 状态 —— 号一旦进 Release 就不能再用
（见 docs/releasing.md「唯一重要的一条规则」）。

## 子命令

    resolve   算出 VERSION / BUILD / REUSED，写到 $GITHUB_OUTPUT 与 $GITHUB_ENV
    apply     把 VERSION / BUILD 落进 project.yml（每个 target 各一份）、
              Resources/Info.plist、CHANGELOG.md 顶部；**幂等**（重复跑不重复加条目）

退出码：0 = 成功；1 = 前置条件不满足（文件缺失 / 版本号读不出 / 未导出环境）。

## 与既有守卫的关系

`apply` 之后必须过 `Resources/Scripts/release_check.py vX.Y.Z`：
它机械核对 project.yml 全部副本 / Info.plist / CHANGELOG 顶部 / tag 名四处一致
（R-GIT-1：v0.3.823 的产物曾叫 0.3.814）。本脚本不重复实现这套核对。
"""

import os
import re
import subprocess
import sys
import time

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PROJECT_YML = os.path.join(REPO, "project.yml")
INFO_PLIST = os.path.join(REPO, "Resources", "Info.plist")
CHANGELOG = os.path.join(REPO, "CHANGELOG.md")

# CHANGELOG 自动条目最多列多少条提交（超出的折叠成一行「…另有 N 条」）
MAX_CHANGELOG_BULLETS = 40


# ─────────────────────────── 读写工具 ───────────────────────────


def read_text(path):
    """按原样读，**不转行尾**（仓库是 CRLF，转成 LF 会造成整文件 diff）。"""
    with open(path, "r", encoding="utf-8", newline="") as fh:
        return fh.read()


def write_text(path, text):
    """按原样写，**不做行尾转换**（newline=''）。"""
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)


def sh(*args):
    """跑一条命令，返回 (returncode, stdout)。失败不抛（由调用方判断）。"""
    try:
        p = subprocess.run(args, cwd=REPO, capture_output=True, text=True)
        return p.returncode, p.stdout.strip()
    except OSError:
        return 127, ""


def emit(key, value):
    """同时写 GITHUB_OUTPUT 与 GITHUB_ENV（缺哪份就不写哪份，本地跑也能用）。"""
    for var, fmt in (("GITHUB_OUTPUT", "%s=%s\n"), ("GITHUB_ENV", "%s=%s\n")):
        p = os.environ.get(var)
        if not p:
            continue
        with open(p, "a", encoding="utf-8") as fh:
            fh.write(fmt % (key, value))


# ─────────────────────────── 版本号解析 ───────────────────────────


def parse_version(text):
    """'0.3.891' → (0, 3, 891)；解析失败返回 None."""
    m = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", text.strip())
    return tuple(int(g) for g in m.groups()) if m else None


def fmt_version(tup):
    return "%d.%d.%d" % tup


def read_project_versions():
    """project.yml 顶层（第一处）的 MARKETING_VERSION / CURRENT_PROJECT_VERSION.

    只认 `KEY: "value"` 形式、且不在注释里（行首允许空白，行首出现 `#` 则跳过）。
    """
    text = read_text(PROJECT_YML)
    out = {}
    for key in ("MARKETING_VERSION", "CURRENT_PROJECT_VERSION"):
        m = re.search(r"^[ \t]*" + key + r":[ \t]*\"([^\"]+)\"", text, re.MULTILINE)
        if not m:
            sys.exit("ERROR project.yml 里读不到 %s（顶层 settings.base）" % key)
        out[key] = m.group(1).strip()
    return out


def remote_tags():
    """远端所有 v* tag 的版本元组集合（dist 端读，diff 不需要本地 tag 对象）."""
    rc, out = sh("git", "ls-remote", "--tags", "origin", "refs/tags/v*")
    if rc != 0:
        # 读不到远端 tag 时**不许猜**：宁可报错重跑，也不要重复用一个已发布的号
        sys.exit("ERROR git ls-remote 失败（读不到远端 tag，无法判断版本号是否已用掉）")
    versions = set()
    for line in out.splitlines():
        ref = line.split("\t")[-1].strip()
        ref = ref.replace("refs/tags/", "").removesuffix("^{}").lstrip("v")
        tup = parse_version(ref)
        if tup:
            versions.add(tup)
    return versions


def resolve_version():
    """返回 (version_str, build_str, reused_bool)."""
    proj = read_project_versions()
    proj_ver = parse_version(proj["MARKETING_VERSION"])
    if not proj_ver:
        sys.exit("ERROR project.yml 的 MARKETING_VERSION 不是 x.y.z：%r"
                 % proj["MARKETING_VERSION"])
    proj_build_raw = proj["CURRENT_PROJECT_VERSION"]
    if not proj_build_raw.isdigit():
        sys.exit("ERROR project.yml 的 CURRENT_PROJECT_VERSION 不是整数：%r" % proj_build_raw)
    proj_build = int(proj_build_raw)

    tags = remote_tags()
    # ⚠️ 必须**从 proj 出发逐格往前找**，不能拿 max(tags) 当起点：
    #    本仓远端同时存在 v0.3.x 和 v1.1.x 两条 tag 线（v1.1.x 来自更早的命名期），
    #    取 max 会让 0.3.891 直接跳到 1.1.114 —— 版本线当场断掉。
    cand = proj_ver
    steps = 0
    while cand in tags:
        cand = (cand[0], cand[1], cand[2] + 1)
        steps += 1
    build = proj_build + steps
    reused = steps == 0

    print("proj  = %s (build %d)" % (fmt_version(proj_ver), proj_build))
    print("tags  = %d 个已发布版本，其中 0.3.x 线最高 = v%s"
          % (len(tags), fmt_version(max([t for t in tags if t[:2] == proj_ver[:2]] or [proj_ver]))))
    if reused:
        print("=> v%s 不在远端 ⇒ 复用当前版本号（上次没发成）" % fmt_version(cand))
    else:
        print("=> v%s..v%s 已在远端 ⇒ 跳过 %d 个已用掉的号"
              % (fmt_version(proj_ver), fmt_version((cand[0], cand[1], cand[2] - 1)), steps))
    print("=> VERSION=%s BUILD=%d REUSED=%s" % (fmt_version(cand), build, reused))
    return fmt_version(cand), str(build), reused


# ─────────────────────────── CHANGELOG ───────────────────────────


def changelog_bullets(version):
    """上一次发版之后到 HEAD 的非合并提交（失败时退回最近 12 条）."""
    tags = sorted(remote_tags())
    prev = None
    for t in tags:
        if t < parse_version(version):
            prev = t
    subjects = []
    if prev:
        rc, out = sh("git", "log", "--no-merges", "--pretty=%s",
                     "v%s..HEAD" % fmt_version(prev))
    else:
        rc, out = sh("git", "log", "--no-merges", "--pretty=%s", "-n", "12")
    if rc != 0:
        rc, out = sh("git", "log", "--no-merges", "--pretty=%s", "-n", "12")
    subjects = [s.strip() for s in out.splitlines() if s.strip()]
    if not subjects:
        return ["- （本次发布未纳入新的提交）"]
    bullets = ["- " + s for s in subjects[:MAX_CHANGELOG_BULLETS]]
    if len(subjects) > MAX_CHANGELOG_BULLETS:
        bullets.append("- …另有 %d 条提交，见提交历史" % (len(subjects) - MAX_CHANGELOG_BULLETS))
    return bullets


def prepend_changelog(version):
    text = read_text(CHANGELOG)
    if re.search(r"^##\s*\[" + re.escape(version) + r"\]", text, re.MULTILINE):
        print("CHANGELOG 已有 [%s] 段落，跳过" % version)
        return False
    nl = "\r\n" if "\r\n" in text else "\n"
    entry = ["## [%s] - %s" % (version, time.strftime("%Y-%m-%d")), "",
             "### 本次构建纳入的提交（CI 自动生成）", ""] + changelog_bullets(version) + ["", ""]
    write_text(CHANGELOG, nl.join(entry) + text)
    print("CHANGELOG 已插入 [%s] 段落" % version)
    return True


# ─────────────────────────── apply ───────────────────────────


def apply_version(version, build):
    # ① project.yml：**每一处** target 的版本号都要改（swift_version_sync_guard V3 要求
    #    扩展的 CFBundleVersion 不低于主 App；release_check 要求所有副本一致）
    text = read_text(PROJECT_YML)
    for key, val in (("MARKETING_VERSION", version), ("CURRENT_PROJECT_VERSION", build)):
        pat = r"^([ \t]*" + key + r":[ \t]*)\"[^\"]*\""
        text, n = re.subn(pat, lambda m: m.group(1) + '"%s"' % val, text, flags=re.MULTILINE)
        if n == 0:
            sys.exit("ERROR project.yml 里没有 %s 可改" % key)
        print("project.yml  %s × %d → %s" % (key, n, val))
    write_text(PROJECT_YML, text)

    # ② Resources/Info.plist（CFBundleShortVersionString / CFBundleVersion 是**字面量**，
    #    不是 $(MARKETING_VERSION)，所以必须在文件里改；改 build setting 不会生效）
    plist = read_text(INFO_PLIST)
    for key, val in (("CFBundleShortVersionString", version), ("CFBundleVersion", build)):
        # 三段式：左边 <key>…</key> + 换行缩进 + <string>，右边闭合标签，只换中间的值.
        # ⚠️ 必须把 `<string>` 一起留在替换结果里（只留缩进会把它吃掉，
        #    plist 变成 `<key>…</key>\n\t0.3.892</string>`，解析直接失败）.
        pat = (r"(<key>" + re.escape(key) + r"</key>[ \t]*\r?\n[ \t]*<string>)"
               r"([^<]*)(</string>)")
        plist, n = re.subn(pat, lambda m: m.group(1) + val + m.group(3), plist)
        if n != 1:
            sys.exit("ERROR Info.plist 里 %s 的替换次数=%d（期望 1）" % (key, n))
        print("Info.plist    %s → %s" % (key, val))
    write_text(INFO_PLIST, plist)

    # ③ CHANGELOG 顶部（release_check 要求顶部段落的版本号 == project.yml）
    prepend_changelog(version)


# ─────────────────────────── main ───────────────────────────


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ("resolve", "apply"):
        sys.exit("用法: release_version.py {resolve|apply}")

    if sys.argv[1] == "resolve":
        version, build, reused = resolve_version()
        emit("VERSION", version)
        emit("BUILD", build)
        emit("REUSED", "true" if reused else "false")
        return 0

    version = os.environ.get("VERSION", "").strip()
    build = os.environ.get("BUILD", "").strip()
    if not parse_version(version) or not build.isdigit():
        sys.exit("ERROR apply 需要 VERSION=x.y.z 与 BUILD=<整数>（先跑 resolve）")
    apply_version(version, build)
    return 0


if __name__ == "__main__":
    sys.exit(main())
