#!/usr/bin/env python3
"""v3.0.0 统一局域网服务：把旧的网页服务从 iOS 源码里剥离，并开放 TransferEngine 的底层 socket 工具给 ServiceEngine 扩展使用。

脚本可重复执行（已应用时不会再产生改动）。
"""
import os
import sys

ROOT = os.getcwd()
SRC = os.path.join(ROOT, "Sources")


def read(name):
    with open(os.path.join(SRC, name), encoding="utf-8") as f:
        return f.read()


def write(name, text):
    with open(os.path.join(SRC, name), "w", encoding="utf-8") as f:
        f.write(text)


def main():
    if not os.path.isdir(SRC):
        print("Sources 目录不存在，当前目录：", ROOT)
        sys.exit(1)

    # 1. 删除旧的 HTML 网页服务
    for name in ("WebServer.swift", "WebPages.swift"):
        p = os.path.join(SRC, name)
        if os.path.exists(p):
            os.remove(p)
            print("removed", name)

    # 2. TransferEngine.swift：开放底层工具 + 把新命令分发给 ServiceEngine 扩展
    s = read("TransferEngine.swift")
    orig = s

    for pat in (
        "private func onMain(",
        "private struct HeaderReadResult",
        "private func sendCommand(",
        "private func connectTcp(",
        "private func writeAll(",
        "private func writeLine(",
        "private func readHeaderLine(",
        "private func setNoSigPipe(",
        "private func setTimeout(",
    ):
        s = s.replace(pat, pat.replace("private ", "", 1))

    if "handleServiceCommand" not in s:
        anchor = (
            '        if msgType == "speedtest" {\n'
            "            handleSpeedTest(fd: fd, obj: obj)\n"
            "            return\n"
            "        }\n"
        )
        assert anchor in s, "handleIncoming 的 speedtest 分发锚点不存在"
        dispatch = (
            '        if msgType == "health" {\n'
            "            writeLine(fd: fd, [\n"
            '                "type": "health_ok",\n'
            '                "name": store.deviceName,\n'
            '                "version": TransferEngine.appVersion,\n'
            '                "port": Int(TransferEngine.tcpPort)\n'
            "            ])\n"
            "            return\n"
            "        }\n"
            '        if msgType == "docs_list" || msgType == "doc_get" || msgType == "doc_put" || msgType == "doc_delete"\n'
            '            || msgType == "share_list" || msgType == "share_delete"\n'
            '            || msgType == "share_download" || msgType == "share_upload" {\n'
            "            handleServiceCommand(fd: fd, obj: obj)\n"
            "            return\n"
            "        }\n"
        )
        s = s.replace(anchor, anchor + dispatch, 1)

    if s != orig:
        write("TransferEngine.swift", s)
        print("patched TransferEngine.swift")

    # 3. ToolsView.swift：移除旧的网页版文件共享页与网络信息页（新实现位于 ShareToolsView.swift）
    t = read("ToolsView.swift")
    orig_t = t
    start_marker = "// =====================================================================\n// 文件共享站"
    end_marker = "struct DocumentExportPicker"
    if start_marker in t:
        a = t.index(start_marker)
        b = t.index(end_marker)
        t = t[:a] + t[b:]
    net_marker = "// =====================================================================\n// 网络信息"
    if net_marker in t:
        a = t.index(net_marker)
        t = t[:a].rstrip() + "\n"
    t = t.replace(
        'title: "文件共享站",\n                            subtitle: "用浏览器与电脑互传文件，手机当文件服务器"',
        'title: "文件共享",\n                            subtitle: "在已配对设备之间互相上传、下载共享文件，不需要浏览器"',
    )
    if t != orig_t:
        write("ToolsView.swift", t)
        print("patched ToolsView.swift")

    print("apply_v3 done")


if __name__ == "__main__":
    main()
