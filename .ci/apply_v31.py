#!/usr/bin/env python3
"""v3.1.0 查看屏幕（屏幕共享）小补丁：只改动大文件里的少量锚点，可重复执行（幂等）。

- TransferEngine.swift：handleIncoming 增加 screen_req 分发
- ToolsView.swift：工具首页增加「查看屏幕」入口
- ServiceEngine.swift：appVersion 更新为 3.1.0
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

    changed = False

    # 1. TransferEngine.swift：分发 screen_req
    s = read("TransferEngine.swift")
    if '"screen_req"' not in s:
        anchor = '        if msgType != "offer" { return }\n'
        assert anchor in s, "handleIncoming 的 offer 锚点不存在"
        dispatch = (
            '        if msgType == "screen_req" {\n'
            '            handleScreenRequest(fd: fd, obj: obj)\n'
            '            return\n'
            '        }\n'
        )
        s = s.replace(anchor, dispatch + anchor, 1)
        write("TransferEngine.swift", s)
        changed = True
        print("patched TransferEngine.swift")

    # 2. ToolsView.swift：工具首页加入「查看屏幕」
    t = read("ToolsView.swift")
    if "ScreenMirrorView()" not in t:
        anchor = (
            "                    NavigationLink {\n"
            "                        ShareFilesView()\n"
        )
        assert anchor in t, "ToolsView 的 ShareFilesView 锚点不存在"
        entry = (
            "                    NavigationLink {\n"
            "                        ScreenMirrorView()\n"
            "                    } label: {\n"
            "                        ToolCardRow(\n"
            '                            systemImage: "rectangle.inset.filled.and.person.filled",\n'
            '                            title: "查看屏幕",\n'
            '                            subtitle: "实时查看已配对设备的屏幕，对方需在 App 内允许，可随时停止"\n'
            "                        )\n"
            "                    }\n"
            "                    .buttonStyle(.plain)\n\n"
        )
        t = t.replace(anchor, entry + anchor, 1)
        write("ToolsView.swift", t)
        changed = True
        print("patched ToolsView.swift")

    # 3. ServiceEngine.swift：版本号
    e = read("ServiceEngine.swift")
    if 'static let appVersion = "3.0.0"' in e:
        e = e.replace('static let appVersion = "3.0.0"', 'static let appVersion = "3.1.0"')
        write("ServiceEngine.swift", e)
        changed = True
        print("patched ServiceEngine.swift")

    if not changed:
        print("v3.1 sources already applied")
    print("apply_v31 done")


if __name__ == "__main__":
    main()
