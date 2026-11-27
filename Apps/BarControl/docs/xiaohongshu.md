# 小红书发布稿

## 标题
把 MacBook 的 Touch Bar 救活了：开源一个全能控制栏

## 正文
Touch Bar 一直被认为鸡肋：中看不中用。
我把它改造成了一个常驻的效率控制栏：剪贴板历史、键盘锁、随航、AI 用量、整机功率，全部塞进触控栏中间区域。

几个实际好用的点：
· 剪贴板历史直接显示在触控栏，点一下就能粘
· 键盘锁一键锁定，接上电源自动解锁
· 整机功率实时走向图，能看到充电器瓶颈、iPad 受电功率
· 电源策略：优先充电 / 负载均衡 / 优先放电，手动选择会保持，低电量或设备到阈值才自动回切
· 空闲功耗做到约 1.6% CPU，接近 Loon；采样和动画都做了降频
· 点进模块详情不再和输入法抢 Touch Bar；硬件信息在设置里直接展开
· 设置窗口打开时显示 Dock 图标，关闭后回到菜单栏后台
· 有应用占用触控栏时自动让位，不抢 Safari、Xcode 的位置

已经开源（MIT），支持 macOS 13+ 和带 Touch Bar 的 MacBook Pro，提供 DMG 拖放安装。
主 App 下载（DMG）：https://github.com/cth123456/bar-control/releases/download/v0.40.9/BarControl-0.40.9.dmg
随航连接、断开与修复已内置主 App，无需额外安装伴侣 App。
功能介绍与源码：https://github.com/cth123456/bar-control

#MacBook #TouchBar #macOS #效率工具 #开源 #独立开发

## 配图顺序
1. images/power-flow.png（封面：电源分配）
2. images/touchbar-1.jpg（实拍：触控栏模块）
3. images/../Design/fresh-install-preview/light.png（新用户首次安装预览）
4. 设置 › 硬件（直接显示接口与线缆详情）
5. 展开菜单（脱敏版，隐藏设备名与账号）
