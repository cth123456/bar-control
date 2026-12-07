# 交接文档：三问题排查（语音触控板 / Codex 丢上下文 / 免费模型 502）

生成时间：2026-09-27（本机会话时间 17:5x）；**§4 于同日由一路后台调查补齐并逐条复核后重写**（原文把问题一记为「未定位」，已废弃）。
生成者：上一个 Codex 会话（**全程只读排查，未修改任何文件、未重启任何服务**）
接手者：下一个 GPT / Codex 会话

---

## 0. 给接手 GPT 的指令（可直接复制粘贴）

> 环境：macOS（用户 mac），工作目录 `/Users/mac/Documents/Codex/2026-08-22/new-chat`。
> 背景：用户有三个长期问题，我已做过只读排查并定位到具体代码位置，但没有改任何东西。请接手续做，**先读本文件再动手**。
>
> **问题一（免费模型报错）**：客户端 `model = "deepseek-flash-free"` 现在是个**悬空指针**（当前发布模型里 0 个 `-free`）；真正失败是上游 DeepSeek **付费**账号 402 `out_of_usage`，平时被静默回退到 `jev/auto` 顶掉 104 次，只有会话超过 258,400 token 时才以报错形式冒出来。**已定位**，证据与处置见 §4。
> **问题二（触控板语音）**：点触控板上的语音 pill 没反应。**已定位根因**：`BarControl` 的 `openVoiceAssistant()` 写死打开 `/Applications/本地模型.app`，该路径不存在（真正的 App 是 `/Applications/AI助手.app`，bundle id `com.local.LocalModelVoice`）。修法见 §2。
> **问题三（Codex 丢上下文）**：用户感觉「聊长了就失忆」。**已定位根因**：路由模块 `conversation-window.mjs` 每轮把整个对话裁到「最新 64KB + 系统指令 + 压缩载体 + 最新一条 user 消息」，assistant/历史的对话正文全被丢弃；而客户端 `model_auto_compact_token_limit=900000` 意味着客户端几乎不压缩，所以没有任何摘要能救回来。修法与代码草图见 §3。
>
> 约束（必须遵守）：
> 1) **4202（`io.github.codex-router`）和 4230（`com.thibaultsaintjean.jev-router`）是用户所有 AI 客户端的生产链路**（launchd KeepAlive=true）。改完必须：先跑测试 → 确认链路静默（`usage-events.jsonl` 至少 10 秒没有新写入）→ `launchctl kickstart -k`，然后 `curl http://127.0.0.1:4202/health` 必须 200；失败立刻 `git checkout --` 回滚并重启。注意：**当前正在进行排查的这个 Codex 会话不走 4202**（实测其使用记录不追加到 `usage-events.jsonl`），所以重启不会打断本次排查会话。
> 2) `/Applications/Bar Control.app` 和 `/Applications/AI助手.app` 是用户在用的日常工具。替换前先 `ditto` 备份到 `/Applications/*.bak-<日期>`，装完 `pgrep` 确认进程活着；起不来就回滚并重启。
> 3) 不要删 `*/backups/*`、不要动 `~/.codex/config.toml` 里的 1M / 900K 阈值（见 §5 原因）、不要在没有 git 干净检查的情况下改 `~/.local/share/jev-codex-router`（那是个 git 仓库，可能有人/别的会话有未提交改动）。
> 4) 每步改完要给出「验收证据」（命令 + 输出片段），不要只写「已修复」。

---

## 1. 环境与拓扑（已核实）

```
Codex app（本机）
  model = "deepseek-flash-free"            # ~/.codex/config.toml
  provider = ai_assistant_default
  base_url = http://127.0.0.1:4230/agents/default/v1   # wire_api = "responses"
  model_context_window = 1000000
  model_auto_compact_token_limit = 900000
        │
        ▼
4230  AI助手网关（AI 助手 App 内置）
      launchd: com.thibaultsaintjean.jev-router（KeepAlive=true, RunAtLoad=true）
      args: /Users/mac/.local/bin/python3 ~/.local/share/jev-codex-router/server/jev_server.py
      健康: curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:4230/health → 200
      providers 定义: ~/Library/Application Support/LocalSiriLLM/routes.json
                      （内含 teamorouter-deepseek-flash-free 等路由声明）
      统计: ~/Library/Application Support/LocalSiriLLM/router-stats.json
        │
        ▼
4202  jev codex router（Node，做模型改写/路由/上下文裁剪）
      launchd: io.github.codex-router（KeepAlive=true, RunAtLoad=true）
      args: /opt/homebrew/bin/node ~/.local/share/jev-codex-router/router/src/start.mjs
      健康: curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:4202/health → 200
      根路径 / 返回 401（有鉴权，正常）
        │
        ▼
上游 provider
```

其他相关进程（排查时快照）：
- `/Applications/AI助手.app/Contents/MacOS/LocalModelVoice`，pid 42474，bundle `com.local.LocalModelVoice`
- `/Applications/Bar Control.app/Contents/MacOS/CodexTouchBarNative`，pid 1179

关键路径速查：

| 用途 | 路径 |
| --- | --- |
| Codex 客户端配置 | `~/.codex/config.toml` |
| 路由使用账本（每轮裁剪统计都在这里） | `~/.codex/codex-router/usage-events.jsonl`（23,078 行） |
| 路由上游错误日志 | `~/.codex/codex-router/jev-router-upstream-errors.log`（14 行） |
| 路由主日志 | `~/.codex/codex-router/router.log` |
| 路由源码（git 仓库） | `~/.local/share/jev-codex-router/`（Node 在 `router/`，Python 网关在 `server/`） |
| **上下文裁剪模块** | `~/.local/share/jev-codex-router/router/src/conversation-window.mjs`（260 行） |
| 裁剪模块测试 | `~/.local/share/jev-codex-router/router/test/conversation-window.test.mjs`；集成在 `router/test/routing.test.mjs:9356` |
| BarControl 源码 | `~/Documents/Codex/2026-08-22/new-chat/Apps/BarControl/`（Swift，Packages） |
| BarControl 构建/安装 | `.../Apps/BarControl/build.command`、`install.command` |
| AI助手 语音 App 源码 | `.../Apps/LocalModelVoice/Sources/LocalModelVoice.swift` |
| 触控板状态文件 | `~/Library/Application Support/LocalSiriLLM/touchbar-state.tsv`（空闲时不存在） |
| 语音 App pid 文件 | `~/Library/Application Support/LocalSiriLLM/voice.pid`（当前 42474） ≤ BarControl 用它判断 App 是否活着 |

---

## 2. 问题二：触控板语音「没有输出到触控板」——根因已确认

### 2.1 结论

**触控板的状态显示回路本身是好的**（格式、pid 校验、5 个阶段名两端一致，实测 `voice.pid=42474` 与运行中的 AI助手一致）。真正的缺陷是：**点 pill 的动作写死了一个不存在的 App 路径，所以点它什么都不发生**（只在日志里留一行失败）。

### 2.2 证据

`Apps/BarControl/Sources/CodexTouchBarNative/AppMain.swift:2863`：

```swift
@objc private func openVoiceAssistant() {
    let url = URL(fileURLWithPath: "/Applications/本地模型.app")   // ← 该路径不存在
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
        if let error { AppLog.write("open local model failed=\(error.localizedDescription)") }
    }
}
```

```bash
ls -d "/Applications/本地模型.app"   # → No such file or directory
ls -d "/Applications/AI助手.app"     # → 存在（真正的语音 App）
plutil -p "/Applications/AI助手.app/Contents/Info.plist" | grep CFBundleIdentifier
#   "CFBundleIdentifier" => "com.local.LocalModelVoice"
```

状态回路（两端都核实过，**无需修改**）：
- 写入端 `Apps/LocalModelVoice/Sources/LocalModelVoice.swift:1344-1349`：
  `"\(stage)\t\(label)\n"` 写到 `touchbar-state.tsv`；`stage ∈ {recording, recognizing, thinking, preparing_speech, speaking}`；
  没有阶段时（`:963` 与 `:1344` 分支）直接 `removeItem`，所以空闲时文件不存在是对的。对应标签断言在 `:2693-2703`。
- 读取端 `AppMain.swift:31-53`（`struct LocalModelStatus`）：按 `\t` 切分，要求 `parts[0]` 属于上述 5 个阶段，且 `voice.pid` 里的 pid 必须 `kill(pid,0)==0 || errno==EPERM`，否则返回 `.idle`。
- 刷新：0.25s 的 `sidecarTimer` 轮询（`AppMain.swift` 约 542 行附近）。

### 2.3 修法（建议）

1) `openVoiceAssistant()` 改为「已运行则激活，未运行则按候选路径打开，并记录实际尝试过的路径」：

```swift
@objc private func openVoiceAssistant() {
    let bundleID = "com.local.LocalModelVoice"
    if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
        running.activate(options: [.activateAllWindows])
        return
    }
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let candidates = [
        "/Applications/AI助手.app",
        "/Applications/本地模型.app",                                  // 兼容旧机器
        "\(home)/Documents/Codex/2026-08-22/new-chat/Apps/LocalModelVoice/.build/AI助手.app",
    ]
    var tried: [String] = []
    for path in candidates where FileManager.default.fileExists(atPath: path) {
        tried.append(path)
        let url = URL(fileURLWithPath: path)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error { AppLog.write("open local model failed path=\(path) err=\(error.localizedDescription)") }
            else { AppLog.write("open local model ok path=\(path)") }
        }
        return
    }
    AppLog.write("open local model failed: no candidate existed tried=\(tried)")
}
```

2) 构建安装（脚本会 `swift build -c release` → 覆盖 `/Applications/Bar Control.app` → `pkill` → `ditto` → `lsregister` → `open -n`）：

```bash
APP="/Applications/Bar Control.app"; BAK="/Applications/Bar Control.app.bak-$(date +%Y%m%d-%H%M%S)"
ditto "$APP" "$BAK"                              # 先备份
"/Users/mac/Documents/Codex/2026-08-22/new-chat/Apps/BarControl/install.command"
pgrep -fl CodexTouchBarNative                    # 验收：进程在
```
回滚：`pkill -x CodexTouchBarNative; rm -rf "$APP"; ditto "$BAK" "$APP"; open -n "$APP"`

### 2.4 验收（端到端，不改 App 也能测）

```bash
printf 'thinking\t🧭 本地判断中\n' > "$HOME/Library/Application Support/LocalSiriLLM/touchbar-state.tsv"
# 触控板上语音 pill 应显示「本地判断中」（前提：AI助手 在跑，voice.pid 有效）
rm -f "$HOME/Library/Application Support/LocalSiriLLM/touchbar-state.tsv"   # 测完必须删
```

### 2.5 尚未解决/需要用户决策的部分

- pill 现在**只能打开 App 窗口，不能「点一下就说话」**：AI助手 App 只轮询 `stop.request`（停止通道），没有「开始」通道，`Info.plist` 也没有 URL scheme。若用户想要「点 pill 直接开始对话」，需要 App 侧新增 `start.request` 轮询（或在 BarControl 里用全局快捷键触发），属于**功能新增**，动手前先确认。

---

## 3. 问题三：Codex「老是丢上下文」——根因已确认（客户端阈值不是问题）

### 3.1 机制

`~/.local/share/jev-codex-router/router/src/conversation-window.mjs`：

- `CONVERSATION_WINDOW_TAIL_BYTES = 64 * 1024`（第 34 行附近）：**每轮只保留对话**「最新 64KB 的那一段」；
- 只有三类东西**无条件钉住**（`windowConversation()` 的 emit 循环）：
  1. 指令类消息（`role ∈ {system, developer}`）；
  2. 已压缩历史的载体（包含未识别压缩包的占位文本）；
  3. **最新一条 user 消息**（这一轮要回答的请求）；
- 其余在 frontier 之前的一律丢弃：包括**全部 assistant 回复**和**用户更早的提问**（早期账本记录中位丢弃 **1,631 条/轮**）；
- 边界保护是有的：不切开 tool call 与它的 output、不切开 reasoning 与它所属的 assistant turn、并额外放出 4 项 slack。

**为什么客户端压缩阈值救不了它**：客户端配置 `model_auto_compact_token_limit = 900000` → 客户端自己几乎永远不触发压缩 → 请求里根本不存在「压缩载体」，于是裁剪后剩不下任何历史摘要，模型当然「失忆」。反过来，如果客户端压得很勤，也会丢原文。正确的位置是路由侧：既省 token，又保住最近若干轮对话正文。

### 3.2 账本实测（`~/.codex/codex-router/usage-events.jsonl`）

- 相关字段（`attributes` 里）：`conversationWindowRan / BytesBefore / BytesAfter / BytesSaved / ItemsDropped / TailItems / FrontierIndex / LatestUserIndex / TailBytes`；
- 最近 6,000 条 windowed 轮次：
  - `conversationWindowBytesBefore` 1.54–5.42 MB → `conversationWindowBytesAfter` **仅 69–167 KB**；
  - `inputTokens` 38K–149K；
  - `after / inputTokens ≈ 2.02 字节/token` → **64KB ≈ 3.1 万 token**（对 1M 窗口的客户端来说是 3%）。
- 早期记录包含典型值：`before 3.88MB / after 148KB / dropped 1,631 items`（≈96% 被丢）。

### 3.3 可调开关（已存在，改完不用重启就能生效的部分）

| 环境变量 | 作用 | 生效方式 |
| --- | --- | --- |
| `CODEX_ROUTER_CONVERSATION_WINDOW=0` | 彻底关闭裁剪（kill switch） | 进程环境 |
| `CODEX_ROUTER_CONVERSATION_WINDOW_KB=<n>` | 调 tail 预算，0=只留固定项+当前轮 | **每轮读取**（但变量本身仍需在进程环境里） |
| `CODEX_ROUTER_NATIVE_CONVERSATION_WINDOW=1` | 让 native（provider）轮也裁剪；默认关闭，因为 2026-09-21 观察到裁剪 native 轮会让模型把 tool call 当文本吐出来 | 进程环境 |

注意：这些 env 目前**没有**写进 `io.github.codex-router.plist`（已确认 plist 的 EnvironmentVariables 里没有这些键），要改就得改 plist 或改代码默认值。

### 3.4 推荐修法：给「对话正文」单独一个 pin 预算（保留最近对话，仍然裁工具流量）

在 `conversation-window.mjs` 上做最小增量：

```js
export const CONVERSATION_WINDOW_DIALOGUE_BYTES = 96 * 1024;   // 建议初值

export function conversationWindowDialogueBytes() {
  const raw = process.env.CODEX_ROUTER_CONVERSATION_DIALOGUE_KB;
  if (raw === undefined || raw.trim() === "") return CONVERSATION_WINDOW_DIALOGUE_BYTES;
  const kb = Number(raw);
  if (!Number.isFinite(kb) || kb <= 0) return CONVERSATION_WINDOW_DIALOGUE_BYTES; // 0/非法 → 默认
  return Math.floor(kb * 1024);
}

const isDialogue = (item) => item?.type === "message" && (item.role === "user" || item.role === "assistant");
```

`windowConversation()` 内在 emit 循环之前（`sizes` 已算好之后）加：

```js
const dialogueBudget = conversationWindowDialogueBytes();
const pinnedDialogue = new Set();
let dialogueBytes = 0;
for (let index = input.length - 1; index >= 0; index -= 1) {
  if (!isDialogue(input[index])) continue;
  const size = sizes[index];
  // 至少保留最新一条对话（即使它自己就超预算），之后严格受预算约束
  if (pinnedDialogue.size > 0 && dialogueBytes + size > dialogueBudget) break;
  pinnedDialogue.add(index);
  dialogueBytes += size;
  if (dialogueBytes >= dialogueBudget) break;
}
```

emit 条件加一项：`if (isInstruction(item) || carriesCompactedHistory(item) || index === latestUserIndex || pinnedDialogue.has(index))`；
`emptyStats()` 与返回的 stats 里加 `conversationWindowDialogueItems`、`conversationWindowDialogueBytes`（便于在账本里验收）。

**注意事项（写进实现里，别踩）**：
- 上面「至少保留最新一条」会让极长的单条消息（例如几十 KB 的代码块）单独越过预算——这是故意的：最新一轮不能丢。但要观察 `BytesAfter` 是否因此异常膨胀。
- 若一条 assistant 消息被 pin，**它前面紧邻的 `reasoning` 项也应一起 pin**（保持现有「不切开 reasoning 与 assistant turn」的语义），可在 pin 时向上看一项。
- 预算总量要盯住：实测上游在 `inputTokens ≈ 149K` 附近出现过饱和迹象，所以 `dialogue 96KB + tail 64KB ≈ 160KB ≈ 80K token` 加上指令/系统提示后，仍要人工确认 `inputTokens` 没有长期顶到 150K 以上；超了就下调 `CODEX_ROUTER_CONVERSATION_DIALOGUE_KB`（不必改代码）。
- 不要顺手把 tail 提到很大（例如 1MB）：那等于把「省 token」做没了，也会拖慢每轮。

### 3.5 测试与部署

```bash
cd ~/.local/share/jev-codex-router
git status --short && git log --oneline -3        # 确认没人未提交的改动，别覆盖别人的活
# 改 router/src/conversation-window.mjs（+ 可选：router/test/conversation-window.test.mjs 增加用例）
node --test router/test/conversation-window.test.mjs
# 若 package.json 有 test 脚本：npm test（在 router/ 目录下）
```

新增测试建议用例：
1. 「工具流量被裁掉，但最近 N 轮 user/assistant 正文仍在」（断言两条消息都在输出里）；
2. 「对话预算为 0 或非法值时回落到默认，而不是把对话全丢」；
3. 「最新一条 user 消息即使超过预算也保留」；
4. 「被 pin 的 assistant 消息前面的 reasoning 一并保留」。

部署（4202 是生产链路，先等静默）：
```bash
L="$HOME/.codex/codex-router/usage-events.jsonl"
while :; do s1=$(stat -f %m "$L"); sleep 10; [ "$(stat -f %m "$L")" = "$s1" ] && break; done   # 约需 10-30s
launchctl kickstart -k "gui/$(id -u)/io.github.codex-router"
sleep 2; curl -s -o /dev/null -w 'health=%{http_code}\n' http://127.0.0.1:4202/health   # 期望 200
```
回滚：`git -C ~/.local/share/jev-codex-router checkout -- router/src/conversation-window.mjs && launchctl kickstart -k gui/$(id -u)/io.github.codex-router`

### 3.6 验收证据（改完让用户跑几轮真实对话）

```bash
python3 - <<'PY'
import json, os, statistics
p = os.path.expanduser("~/.codex/codex-router/usage-events.jsonl")
rows = []
for line in open(p, errors="replace"):
    try: o = json.loads(line)
    except: continue
    a = o.get("attributes") or {}
    if isinstance(a, dict) and a.get("conversationWindowRan"):
        rows.append(a)
tail = rows[-20:]
for a in tail:
    print(a.get("conversationWindowBytesBefore"), "→", a.get("conversationWindowBytesAfter"),
          "| dropped", a.get("conversationWindowItemsDropped"),
          "| dialogue", a.get("conversationWindowDialogueBytes"), "| inputTokens", a.get("inputTokens"))
PY
```
期望：`BytesAfter` 从 69–167KB 升到约 230–300KB（保留对话正文），`dialogue*` 字段非零，`inputTokens` 仍显著低于 150K。

---

## 4. 问题一：免费模型报错 —— 真身是**上游 402（DeepSeek 付费额度用尽）+ 大会话下回退链失效**

> 本节由一路后台调查得出，关键项已在 2026-09-27 逐条复核（下表标注「复核」的具体数字都亲眼验证过）。

### 4.1 结论

1. **客户端选的是个悬空指针**：`~/.codex/config.toml` 第 2 行仍是 `model = "deepseek-flash-free"`，但当前发布的 18 个模型里**没有任何 `*-free`**（复核：`merged-models.json` 共 18 个模型、`-free` 出现 0 次；`enabled-providers.json` 只有 `{"providers":["deepseek"]}`）。`deepseek-flash-free` 现在不属于发布模型集。
2. **上游真正的失败是 402 `out_of_usage`**，即 `api.deepseek.com`（**付费**账号）返回额度不足，不是本地路由配置错误。复核：`router.log` 里 `status=402` 出现 **292 次**；后台调查从另一路日志得到的时段分布为 09-23 13 时起、09-26 18 时后转 200 —— **09-23 就已经开始 402，早于 DSH 的 09-26 10:55 与 09-27 03:48 两次设置切换**，所以起点不是「免费池被清空」。
3. **绝大多数时候用户没感觉**：本地回退把 402 静默换成 `jev/auto` 顶过去了 —— 复核：`outcome=200` **104 次**。真正冒到用户面前是回退也接不住：
   - `context-too-small` **24 次**（复核）：`jev/auto` 上限 **258,400 token**，而用户的会话已经超过它；
   - `no-candidate` **37 次**（复核）：候选耗尽。
4. 所以触发条件是「**会话过大 + 付费额度用尽**」，与「免费池被清空」之间没有直接因果。免费池消失只解释了**为什么流量会落到付费账号上、以及为什么没人兜底**。
5. 「免费」其实是两套东西、现状不同：
   - **A. 本地路由自带的 free 路由：没被删，只是没启用。** `litellm.yaml` 里 `nousresearch-*-free` ×6、`opencode-free-*`、`openrouter-union-alpha` 等条目还在磁盘上，但没有启用（见结论 1 的 `enabled-providers.json`）。准确说法是「没选它们」。
   - **B. TeamoRouter 那套（`deepseek-flash-free`、`glm-5.3-flash-free`）：确实没了。** 当前 DSH provider 表（`~/.dsh/settings.yaml`）只剩 "Codex Router"（12 个）+ "DeepSeek 官方直连"（2 个）；复核：在 `~/.dsh/settings.yaml` 里 grep 不到 `teamorouter`，它只存在于备份 `~/.codex/backups/signed-routing-20260923-173638/dsh-settings.yaml` 与旧会话记录里。但 `TEAMOROUTER_API_KEY` **仍在** `~/.dsh/.credentials.yaml`（密钥在、条目没了）。

### 4.2 仍未确证的部分（推断，别再当结论用）

- 「09-26 切换前这些会话真跑在 TeamoRouter 免费通道上」—— 目前只能确证 TeamoRouter 出现在旧会话记录、且已从当前配置消失。
- 「09-23 13 时那波 402 与账单/额度到期有关」—— 需要去 DeepSeek 控制台核对。

### 4.3 现在真正不花 DeepSeek 余额的通路（复核）

发布模型 18 个，其中走订阅的 `gpt-*` 共 13 个，含 **`gpt-5.6-sol-1m`「GPT-5.6-Sol (1M context)」**（对 >258k 的大会话正好合适）、`gpt-5.6-sol`、`gpt-6-sol`、`gpt-6-astra`、`gpt-5.6-terra`、`gpt-6-luna`、`gpt-daybreak-*`、`gpt-5.5`、`gpt-5.4` 等；另有 4 个 `deepseek/*`（API 付费）与 `jev/auto`（258,400 上限）。

### 4.4 处置建议（按优先级）

1. **立刻可用**：把 `~/.codex/config.toml` 第 2 行改成真实存在的 slug（建议 `gpt-5.6-sol-1m`，或 `gpt-5.6-sol`）——一行改动、可秒回滚；或给 DeepSeek 充值/提额。`jev/auto` 也能用，但会话一超 258k 又会 `context-too-small`。
2. **修悬空引用**：同第 1 步（两者是同一件事）；改完确认 Codex app 重读到新 slug（必要时重启 Codex app，别在长任务中途做）。
3. **想恢复免费池**：要么在路由里勾上 free provider（现在只启用 `deepseek`），要么照 09-23 备份把 `teamorouter` 块加回 DSH 设置（密钥还在）。**提醒**：这类免费池对 >258k 的大会话大概率接不住，它只适合小请求兜底。
4. **可查**：去 DeepSeek 控制台核对 09-23 13 时那波 402 是否为额度到期/账单问题。

### 4.5 复核命令

```bash
grep -c 'status=402'           ~/.codex/codex-router/router.log   # → 292
grep -c 'outcome=200'          ~/.codex/codex-router/router.log   # → 104
grep -c 'context-too-small'    ~/.codex/codex-router/router.log   # → 24
grep -c 'no-candidate'         ~/.codex/codex-router/router.log   # → 37
cat ~/.codex/codex-router/enabled-providers.json                  # → providers: ["deepseek"]
python3 -c "import json,os;d=json.load(open(os.path.expanduser('~/.codex/codex-router/merged-models.json')));print(len(d['models']));print([m['slug'] for m in d['models']])"
grep -r "teamorouter" ~/.dsh/ 2>/dev/null; grep -o TEAMOROUTER_API_KEY ~/.dsh/.credentials.yaml
```

---

## 5. 雷区 / 不要做的事

1. **不要盲改客户端的 1M / 900K**：调小会让 Codex 频繁自压缩，用户体验更差（丢原文）；调大没意义。当前的「丢上下文」根因在路由侧裁剪，修那里。
2. **不要在链路繁忙时重启 4202/4230**：用户所有 AI 客户端都在上面（launchd KeepAlive）。用 §3.5 的静默检查；这个排查会话本身不走 4202，重启不会打断它。
3. **不要覆盖 `/Applications/AI助手.app`**（用户的语音主入口）——第 2 项只需要改 BarControl。
4. **不要删除** `~/Library/Application Support/LocalSiriLLM/backups/*`（那里有用户多代 App 备份）。
5. 改 `~/.local/share/jev-codex-router` 前先 `git status`，改完**提交**（那是 git 仓库，提交才能回滚/被上游同步看见）。
6. `CODEX_ROUTER_NATIVE_CONVERSATION_WINDOW` 保持默认关闭（历史上有 native 轮裁剪导致 tool call 被当文本输出的记录）。
7. **不要为了让 `deepseek-flash-free` 「重新存在」而照旧备份盲目恢复 teamorouter 块**：那套免费池对 >258k 的会话接不住（`jev/auto` 已经是 258,400 上限的兜底，仍会 `context-too-small`）。修悬空指针最省事的路子是切成订阅制的 `gpt-5.6-sol-1m`。
8. 改 `~/.codex/config.toml` 属于**用户日常客户端行为变更**，动手前后都要把「改了什么、怎么回滚」写清楚（备份原文件为 `config.toml.bak-<日期>`）。

---

## 6. 一句话总结

- 触控板：坏在「点开的是不存在的历史 App 名」，**一行路径**（外加已运行则激活）就能修好；状态回路本来正常。
- 丢上下文：路由每轮只留最新 64KB、把对话正文当垃圾丢掉；**加一个「对话正文 pin 预算」**（建议 96KB、可 env 调）即可，客户端阈值不用动。
- 免费模型报错：**已定位** —— 客户端指着不存在的 `deepseek-flash-free`，流量落到付费 DeepSeek 账号、402 后静默回退 `jev/auto`，会话超 258,400 token 时回退失效才报错。最快修法：`config.toml` 第 2 行改成 `gpt-5.6-sol-1m`（走订阅）。详见 §4。
