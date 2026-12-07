# MacBook 内建屏幕控制

## 实现边界

macOS 没有公开的 API 可以在保持屏盖打开时关闭内建面板。Bar Control 通过运行时解析私有 `CGSConfigureDisplayEnabled`，并使用 `CGSGetDisplayList` 保留被关闭面板的显示器 ID；配置只作用于当前登录会话。若系统不提供这些符号，功能安全地不可用。

关闭前必须检测到一台真实、点亮的外接屏。关闭后重新读取系统状态，只有在内建屏确实已关闭、外屏仍点亮且外屏成为主屏时才算成功；任一条件不满足就尝试回滚。最后一台真实外屏消失时，显示器重配置回调与 1 秒看门狗都会尝试恢复内屏；Bar Control 正常退出时也会恢复。私有 API 如果失效，可在终端执行：

```sh
'/Applications/Bar Control.app/Contents/MacOS/CodexTouchBarNative' --restore-internal-display
```

首次使用时，当前 Mac 型号与 macOS build 会进行 20 秒试用；需要在设置页点「确认外屏正常，保持外接屏为主」，否则到时自动恢复。macOS 更新或更换 Mac 后会重新试用。该保护不能把私有 API 变成 Apple 保证的功能：若 WindowServer 或显示器驱动完全拒绝恢复，注销或重启仍可能是最后恢复手段。

## 开源参考

以下只借鉴实现方式和故障经验；Bar Control 不下载或运行这些项目的二进制，也没有把它们作为运行依赖。

- [zy0816/ScreenOff (DisplayToggle)](https://github.com/zy0816/ScreenOff) — MIT，39 stars，最新提交 2026-10-10。最接近本功能：`CGSConfigureDisplayEnabled` / `CGSGetDisplayList`、硬件镜像状态、虚拟显示器识别、断开时恢复及紧急恢复路径。
- [yutsuki3/AutoBlackout](https://github.com/yutsuki3/AutoBlackout) — MIT，1 star，最新提交 2026-12-01。参考其外接屏断开保护、恢复入口和“按 Mac 型号 + 系统 build 验证后才启用”的安全思路；它报告的实机验证机型是 M3，并非本机 M1。
- [Attiv/clamOpen](https://github.com/Attiv/clamOpen) — MIT，27 stars，最新提交 2026-06-05。参考其内屏开关和独立恢复工具；其 README 的实机验证记录不是本机 MacBookPro17,1 / macOS 27.2.1。
- [jakehilborn/displayplacer](https://github.com/jakehilborn/displayplacer) — MIT，约 4.5k stars，适合配置分辨率与排列，也能设置显示器 enabled 状态；它是通用 CLI/排列工具，不提供 Bar Control 所需的拔屏恢复保护。

## 本机验证范围

本机只读探测确认 macOS 27.2.1 / MacBookPro17,1 当前能解析所需私有符号；构建和单元测试不实际关闭屏幕。真实开关只有用户在设置里主动启用时才执行，并要求首次试用确认。未确认支持 Intel、其他 Apple Silicon 型号或未来 macOS build。

## ScreenOff MIT notice

显示器枚举与虚拟显示器识别参考了 ScreenOff (DisplayToggle) 的公开实现。该项目的 MIT 许可如下：

```text
MIT License

Copyright (c) 2026 zy0816

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
