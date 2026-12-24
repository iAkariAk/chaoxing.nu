# Chaoxing.nu

非官方学习通cli客户端，由Nushell实现。
把课程、章节、作业、考试、签到、课表、消息、网盘和笔记结构化解析，并流式返回。

在 Nushell `0.118.0` 上验证，全部命令的详细参数与示例可直接用 `help cx <命令>` 查看。

## 依赖与快速开始

需要注册与当前 Nushell 版本匹配的 `nu_plugin_query`。
可选外部工具：扫码登录需要 `zbarimg` 和 `qrencode`，大文件下载与断点续传需要支持 `%header{}` 的 `curl`。

```nu
use cx
cx doctor                                                   # 检查本地依赖
cx session login | cx load                                  # 扫码登录并加载到 $env.CX_SESSION
cx whoami --redact | first                                  # 使用redact脱敏
cx courses --all | select -o name teacher semester | take 5 # 列出前五个课程的名称，教师，学期信息
```

## 常用管道

### 课程、正文与导出

```nu
let c = cx courses | first
$c | cx course chapters --quick
$c | cx course chapters --quick | first | cx chapter content --format markdown | first
$c | cx course search "实验" --full-text | take 5
$c | cx course export --format markdown -o ./out
```

### 作业、成绩、签到与错题

```nu
cx todo | where deadline? != null | sort-by deadline
cx homework --all | where submitted? == false | select -o name status deadline remaining
cx homework --all --quick | where status == 已完成 | first | cx homework detail --format markdown | first
cx homework --all --quick | where status == 已完成 | first | cx homework detail --collect | cx extract wrong

$c | cx course assessment --collect
$c | cx attendance summary --collect
$c | cx course chapters --quick | cx chapter quizzes
```

### 课表、日历与个人空间

```nu
cx schedule today
cx schedule next
cx schedule | cx calendar export | save --raw lessons.ics
cx todo | where deadline? != null | cx calendar export | save --raw todos.ics

cx messages unread --collect
cx drive quota --collect
cx drive tree --max-depth 3
cx drive search ".pdf" --kind file
cx notebook tree
```

### 资料下载、提取与离线解析

```nu
$c | cx course resources --resolve | where extension? == pdf and downloadable? == true | cx download -o ./资料 --resume
$c | cx course chapters --quick | first | cx chapter content --collect | cx extract links
$c | cx course chapters --quick | first | cx chapter content --collect | cx render markdown

cx api courses | cx parse courses
open --raw homework.html | cx parse homework
```

其他常用入口：`cx exams`、`cx activities`、`$c | cx discussions`、`cx discussion replies`、`cx notices`、`cx notes`、`cx favorites`、`cx groups`、`cx search`、`cx course teachers`、`cx config`、`cx error info`。

## 流式管道、并发与重试

- **流优先**：远程查询默认返回 Nu 流，配合 `first` / `take` 命中即停；需要单条记录本身或完整表时加 `--collect`，继续翻页加 `--all`。
- **并发控制**：`$env.CX_THREAD` 默认为 `3`（范围 `1`–`32`），仅作用于单条管道内的分批并发，设为 `1` 即严格串行。
- **受控重试**：明确只读的 GET 在连接异常、`502/503/504` 或短 `Retry-After` 的 `429` 时有限重试（可通过 `CX_RETRY`、`CX_RETRY_DELAY` 调整，用 `cx config` 查看当前值）；`401/403`、POST 与默认 `cx api get` 不会自动重试。
- **脱敏与诊断**：`--redact` 对姓名、学校、UID、PUID 做等长星号遮盖；`--debug` 输出状态码与耗时。

## 示例：`chaos.nu` 极简 TUI

仓库根目录附带了一个基于Nushell TUI的极简终端界面示例 [`chaos.nu`](chaos.nu)，演示如何用 `cx` 直接拼出可交互的学习通 TUI。

- **四个标签页**：
  - `Profile`：ASCII Banner + `cx whoami` 账号概览
  - `Message`：`cx messages` 会话列表与右侧摘要预览
  - `Homework`：支持 `/` 实时搜索的 `cx homework --all` 表格 + `cx homework detail --format markdown` 实时渲染
  - `Course`：三栏联动（课程 → `cx course chapters --quick` → `cx chapter content --format markdown` 正文预览）
- **交互**：`/` 过滤作业、`c` 复制当前页内容、`v` 在作业页挂起并用 `code` 打开详情。
- **额外依赖**：登录并将凭据保存在 `~/.chaos/session.json`。

```nu
nu chaos.nu
```
