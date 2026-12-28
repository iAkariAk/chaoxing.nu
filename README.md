# Chaoxing\.nu

<p align="center">
    <image src="./assets/logo.svg" width="256" alt="logo" />
</p>

用 Nushell 查询学习通课程、作业、成绩和课表的非官方命令行客户端。

## 快速开始

使用带 SQLite 支持和 `http pool` 的 Nushell（已测试 0.118.0），注册与 Nushell 版本匹配的 `nu_plugin_query`。扫码登录需要 `zbarimg` 和 `qrencode`，大文件下载和断点续传需要支持 `%header{}` 的 `curl`。

```nu
use cx
cx doctor
cx session login | cx load
cx whoami --redact
cx courses --all | select -o name teacher semester | take 5
```

`cx load` 只设置当前环境的 `$env.CX_SESSION`。分享输出前，用 `--redact` 遮盖姓名、学校、UID 和 PUID，并检查正文是否含个人信息。

## 常用管道

```nu
let c = cx courses | first
$c | cx course chapters --quick
$c | cx course search "实验" --full-text | take 5
$c | cx course export --format markdown -o ./out

cx todo | where deadline? != null | sort-by deadline
cx homework --all | where submitted? == false | select -o name deadline
cx schedule | cx calendar export | save --raw lessons.ics
open --raw homework.html | cx parse homework
```

用 `cx mode` 查看并发设置，`cx mode fast` 切换当前 Nu 会话，`cx mode normal` 或 `cx mode default` 恢复默认。要在每次启动时生效，可在 `config.nu` 导入模块后添加 `cx mode fast | ignore`。

| 模式 | 爬取线程 | 下载并发 | 单主机上限 |
|---|---:|---:|---:|
| low | 1 | 1 | 1 |
| normal（默认） | 3 | 1 | 32 |
| fast | 6 | 2 | 32 |
| ultra | 32 | 32 | 32 |

`low` 强制单线程，其他模式可用 `cx download --jobs` 临时覆盖下载并发。手动设置 `CX_THREAD`、`CX_DOWNLOAD_JOBS` 或 `CX_HOST_THREADS` 后，未匹配预设的组合显示为 `custom`。

爬取缓存默认开启。`cx config` 显示配置，`cx cache info` 显示用量。可在 Nu 的 `config.nu` 中设置以下环境变量。

```nu
$env.CX_POOL = true
$env.CX_CACHE = true
$env.CX_CACHE_DIR = ($nu.cache-dir | path join cx)
$env.CX_CACHE_TTL = 30min
$env.CX_CACHE_SIZE = 1000
$env.CX_HOST_THREADS = 32
```

`CX_CACHE_SIZE` 限制索引条目数（1 到 100000），不含下载摘要。每次写入会清理过期和超量索引。索引按会话区分，记录可用入口的序号、对象大小和时长。课程、章节、资料目录仍从平台读取。当前 Nu 进程按会话复用课程补充信息、章节结构、资料和卡片入口，每个缓存目录最多保留 64 条，复用时间不超过 5 分钟，也受上述容量和有效期限制。章节状态和临时参数始终从当次响应解析。`cx resource metadata --summary` 可直接使用摘要，完整查询会重新获取临时地址。批量查询可用 `[{object_id: example}] | cx resource summaries --collect`，每批最多读取 64 条摘要。

单课 `cx course resources --collect` 在多线程模式下在单门课程内复用 Nu 内置作业，动态分配资料目录和章节任务，按原顺序输出。加 `--resolve` 且开启缓存时，元数据查询共享同一并发上限。对象摘要分批写入，提前停止流可能留下未写入的尾批。`--profile` 将传输、申请名额、页面和卡片解析、任务派发及摘要写入的累计耗时输出到标准错误。并发阶段可能重叠，不能相加推算总用时。

`--refresh` 忽略旧索引并更新缓存。`--no-cache` 或 `$env.CX_CACHE = false` 暂停缓存读写，保留原有记录。`cx cache clear --expired` 仅删除过期索引，`cx cache clear --type metadata` 仅清理对象摘要。直接运行 `cx cache clear` 还会删除下载校验记录，保留已下载文件和学习状态。

只下载资源时，`--quick` 跳过学习记录查询。以下管道按课程目录保存文件，重复运行时用 SHA-256 校验本地内容，只处理尚未通过校验的资源。

```nu
cx courses | first | cx course resources --quick --all --pending ./资料 | cx download -o ./资料 --jobs 4 --incremental
```

缓存开启时，普通下载和增量下载都会将文件摘要、大小及修改时间写入缓存目录的 `downloads`，按会话、资源及目标路径区分。`--pending` 和 `--incremental` 需要开启缓存，可分别加 `--fast` 按大小和修改时间快速判断，可能漏掉这两项均未改变的内容修改。已有文件校验失败或缺少记录时默认保留并报告失败，确认可覆盖后加 `--force`。远端同一标识下的内容变化若没有可见的版本或大小变化，需去掉 `--pending` 和 `--incremental` 并用 `--force` 重新下载。

课程列表、章节目录、资料目录、卡片、附件和资源相关查询默认复用 Nu HTTP 连接。用 `$env.CX_POOL = false` 全局关闭，或用 `--no-pool`、`--pool` 覆盖单次命令。开启时外层命令会重置 Nu 全局 HTTP 池并设为手动跳转，内部查询沿用该设置。运行期间请勿在其他任务中重配连接池。文件传输仍由 curl 负责。

只需课程列表页字段时，`cx courses --quick` 可跳过班级补充查询。整门课一次性收集可用以下管道。

```nu
cx courses --quick | first | cx course resources --quick --all --collect
```

遇到 HTTP 429 后，仅对相应主机降低请求并发，30 秒后恢复。`CX_HOST_THREADS` 限制每台主机的并发上限（1 到 32）。

分页查询默认返回流。`--all` 继续翻页，`first` 或 `take` 提前停止，`--collect` 收集为表。用 `help cx courses` 查看示例，用 `cx config` 查看并发和重试设置。

## 章节学习与终端界面

- `$c | cx study plan` 只读预览任务。`cx study run` 和 `cx study resume` 需要 Chrome 与 Playwright CLI，会产生学习记录。浏览器通过临时文件导入会话，强制退出可能留下文件。详见 `help cx study run`。
- `nu chaos.nu` 启动[终端界面](chaos.nu)，另需 `figlet` 和 `glow`。首次运行可能下载字体，扫码登录后会将会话保存到 `~/.chaos/session.json`。
