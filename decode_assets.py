#!/usr/bin/env python3
"""把仓库里的 .b64 文本素材还原成二进制文件（图片/音乐/字体）。

仓库只存文本文件，二进制素材以 base64 形式提交；
本地打开工程或 CI 导出前先运行本脚本还原。
"""
import base64
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent
count = 0
for b64_file in sorted(root.rglob("*.b64")):
    if ".godot" in b64_file.parts:
        continue
    target = b64_file.with_suffix("")  # 去掉 .b64，保留原扩展名
    data = base64.b64decode(b64_file.read_text(encoding="utf-8"))
    target.write_bytes(data)
    print(f"还原 {target.relative_to(root)} ({len(data)} 字节)")
    count += 1
print(f"共还原 {count} 个文件")
if count == 0:
    sys.exit("没有找到 .b64 文件")
