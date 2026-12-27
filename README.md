# Chaoxing\.nu

<p align="center">
    <image src="./assets/logo.svg" width="256" alt="logo" />
</p>

用 Nushell 查询学习通课程、作业、成绩和课表的非官方命令行客户端。

## 快速开始

注册与 Nushell 版本匹配的 `nu_plugin_query`。扫码登录需要 `zbarimg` 和 `qrencode`，大文件下载和断点续传需要支持 `%header{}` 的 `curl`。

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

分页查询默认返回流。`--all` 继续翻页，`first` 或 `take` 提前停止，`--collect` 收集为表。用 `help cx courses` 查看示例，用 `cx config` 查看并发和重试设置。

## 章节学习与终端界面

- `$c | cx study plan` 只读预览任务。`cx study run` 和 `cx study resume` 需要 Chrome 与 Playwright CLI，会产生学习记录。浏览器通过临时文件导入会话，强制退出可能留下文件。详见 `help cx study run`。
- `nu chaos.nu` 启动[终端界面](chaos.nu)，另需 `figlet` 和 `glow`。首次运行可能下载字体，扫码登录后会将会话保存到 `~/.chaos/session.json`。
