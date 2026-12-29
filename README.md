# Chaoxing\.nu

<p align="center">
    <image src="./assets/logo.svg" alt="logo" />
</p>

用 Nushell 查询学习通课程、作业、成绩和课表的非官方命令行客户端。

## 快速开始

要求Nushell 0.118.0+，注册与 Nushell 版本匹配的 `nu_plugin_query`。
扫码登录需要 `zbarimg` 和 `qrencode`，大文件下载和断点续传需要支持 `%header{}` 的 `curl`。

```nu
use cx
cx doctor
cx session login | cx load
cx whoami --redact
cx courses --all | select -o name teacher semester | take 5
```

`cx load` 只设置当前环境的 `$env.CX_SESSION`，不做长期持久化。

## 操作一览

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

## 配置

`cx` 从 `env` 中读取配置，通过 `cx config` 可查看当前配置信息。

## 速度

`cx` 支持四种速度模式，分别影响并发，请按需选择，过多的并发数可能会导致限流、拦截。

使用 `cx mode <mode>` 为当前会话切换。

| 模式           | 爬取线程 | 下载并发 | 单主机上限 |
| -------------- | -------: | -------: | ---------: |
| low            |        1 |        1 |          1 |
| normal（默认） |        3 |        1 |         32 |
| fast           |        6 |        2 |         32 |
| ultra          |       32 |       32 |         32 |

`low` 强制单线程，其他模式可用 `cx download --jobs` 临时覆盖下载并发。手动设置 `CX_THREAD`、`CX_DOWNLOAD_JOBS` 或 `CX_HOST_THREADS` 后，未匹配预设的组合显示为 `custom`。

另外，部分命令支持 `--quick` 参数，跳过学习记录等信息的查询，在不需要这些信息的情况下，这将解析的更快。

例如只需课程列表页字段时，`cx courses --quick` 可跳过班级补充查询:

```nu
cx courses --quick | first | cx course resources --quick --all --collect
```

## 缓存

默认情况下，会缓存爬取内容，减少网络请求数。`cx cache info` 显示用量。

为命令追加 `--refresh` 忽略旧索引并更新缓存， `--no-cache` 暂停缓存读写，保留原有记录。

- 使用 `cx cache clear --expired` 仅删除过期索引，使用 `cx cache clear --type metadata` 仅清理对象摘要。
- 运行 `cx cache clear` 清理一切缓存。

## 重试与恢复

遇到 HTTP 429 后，仅对相应主机会降低请求并发，30 秒后恢复。

## 示例

在此项目 `examples` 中，提供了一些示例，你可以通过 `run examples/` 来使用它们:

- **`chaos.nu`**:简易的 TUI（扫码登录后会将会话保存到 `~/.chaos/session.json`）
- **`bank-export.nu`**: 将题库导出为 `jsonl` 与 `markdown`。