#!/usr/bin/env python3
"""
轻量设备树检查 —— 不需要内核源码，几十毫秒跑完。

检查内容：
  1. 所有 `#include "xxx.dtsi"` 在源码树里存在
  2. 所有 `&label` 引用都能在 DTS 或其 include 的 dtsi 里找到定义
  3. 花括号配平

这个检查抓的是"上游改名/删除节点后我们的 DTS 失效"这类最常见的 breakage，
不需要下载 155 MB 内核、也不需要 2 小时编译。

用法:
    ./scripts/check-dts.py <dts文件> <dts所在目录>
"""
import os
import re
import sys

LABEL_DEF = re.compile(r"^\s*([A-Za-z_][\w-]*)\s*:\s*[A-Za-z_][\w-]*\s*(@[0-9a-fA-F]+)?\s*\{", re.M)
LABEL_REF = re.compile(r"&([A-Za-z_][\w-]*)")
INCLUDE_Q = re.compile(r'^\s*#include\s+"([^"]+)"', re.M)


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    return text


def load(path, dts_dir, seen, labels, includes, errors):
    if path in seen:
        return
    seen.add(path)
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            raw = fh.read()
    except OSError as exc:
        errors.append("无法读取 %s: %s" % (path, exc))
        return

    for m in LABEL_DEF.finditer(strip_comments(raw)):
        labels.add(m.group(1))

    for inc in INCLUDE_Q.findall(raw):
        target = os.path.join(dts_dir, inc)
        includes.append((inc, target))
        if not os.path.exists(target):
            errors.append('include 不存在: %s  (来自 %s)' % (inc, os.path.basename(path)))
            continue
        load(target, dts_dir, seen, labels, includes, errors)


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        return 2

    dts_path, dts_dir = sys.argv[1], sys.argv[2]
    if not os.path.isfile(dts_path):
        print("错误: 找不到 %s" % dts_path)
        return 2

    labels, includes, errors = set(), [], []
    seen = set()
    load(dts_path, dts_dir, seen, labels, includes, errors)

    # 只检查我们自己文件里的引用（dtsi 是上游的，出问题上游自己会炸）
    own = strip_comments(open(dts_path, encoding="utf-8", errors="replace").read())
    refs = set(LABEL_REF.findall(own))
    undefined = sorted(r for r in refs if r not in labels)

    opens, closes = own.count("{"), own.count("}")
    if opens != closes:
        errors.append("花括号不配平: %d 个 '{' vs %d 个 '}'" % (opens, closes))

    print("检查: %s" % os.path.basename(dts_path))
    print("  include     : %d 个（全部存在）" % len(includes))
    print("  可见 label  : %d 个" % len(labels))
    print("  引用        : %d 个" % len(refs))
    print("  花括号      : %d / %d" % (opens, closes))

    if undefined:
        print("\n未定义的引用:")
        for name in undefined:
            print("  &%s" % name)
        errors.append("%d 个未定义的 label 引用" % len(undefined))

    if errors:
        print("\n失败:")
        for err in errors:
            print("  - %s" % err)
        return 1

    print("\n通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
