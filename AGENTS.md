# cx 维护指南

## API 约定

公开命令声明各输入和输出模式的管道签名，只承诺稳定字段。`oneof<T, nothing>` 允许空值，键仍须存在。列表在零行或一行时仍保留列表语义。脱敏、调试、超时和分页范围不改变结果结构。

| 场景 | 返回类型 |
| --- | --- |
| 单对象、正文、标量 | 直接返回记录、正文或标量，无需 `--collect` |
| 分页列表 | 单页和 `--all` 均返回表流，`--collect` 收集为表 |
| 非分页列表 | 可直接返回表 |
| 一对一查询 | 记录输入返回记录，表输入逐行输出表流。批量 `--collect` 不影响单条结果 |
| 一对多查询 | 单条输入也返回列表 |
| 统计 | 整体返回记录或标量，分组返回表 |

- 分页优先用 `cx/internal/net.nu` 的 `pages` 或 `paginate`，按服务端页码、游标或下一页链接推进，保序、检测循环并传播错误。首条输出前不收集整个上游。聚合仅收集必要范围并在帮助中说明。
- `cx api` 获取响应，`cx parse` 只处理输入，业务命令复用解析逻辑并补充上下文。`--raw` 和 `--full` 保留源数据。内部保留关联字段，公开输出前按需用 `cx/internal/privacy.nu` 的 `output` 或 `stream` 脱敏，再渲染格式。
- 中文帮助首行概述用途，参数说明写在签名旁，提供可解析的 `@example`。枚举使用 `string@[...]` 并在执行时校验。闭包签名、字段、状态和边界写入命令帮助。README 只保留必要依赖、重要副作用和简短管道，不写迁移记录、临时排查结论或固定命令数。

## 错误定位

- 输入校验保留已有 `msg` 和 `CX_*` 分类，用中文说明约束。能安全定位调用方输入时，为 `error make` 添加 `labels: [{text: '修正提示' span: (metadata $arg).span}]`。冲突参数分别标注。
- 转换、合并默认值或延迟执行前，按需保存原始 span 并随校验上下文传递，避免提前消费流或写入公开结果。
- 远端错误、位置不可靠或展示整行源码可能泄密时不加标签。错误文本不得包含敏感值、原始响应或未脱敏异常。用合成输入验证调用位置、无标签回退和隐私保护。

## 数据与会话

- `cx/internal/session.nu` 优先解析显式 `--session`，仅在值为 `null` 时回退到 `$env.CX_SESSION`。`cx load` 只改变当前环境。请求和重定向都须校验 HTTPS 主机，禁止向第三方转发 Cookie。
- 省略无依据的字段，保留零值、`false` 和有意义的空列表。区分页面原值、补充接口结果和推算值。按业务标识关联，避免仅按标题匹配，不用其他标识或类型代替名称。
- 联合匹配课程与班级。学期以明确字段为准，主页 `chapterId=0` 表示未指定章节。父章节来源有依据时标注 `parent_source`。
- 按索引读取卡片，保留有标识的空卡。只有明确的越界模板才能结束自动遍历，不得用 `studentstudyAjax` 统计卡片。普通附件的 `_jobid` 不足以证明是任务点。统计与卡片状态冲突时保留来源和冲突标志。
- 解析 HTML 不执行脚本、不主动加载媒体。未知模板、导航外壳和权限错误不能当成空列表。不得推造下载地址、成绩或不可见字段。

## 章节学习

- 公开仓库只提供通用弹题闭包。私有策略、AI 调用、模型配置、密钥和个人题库留在仓库外。示例用手动输入或返回 `null` 的闭包。
- 未提供闭包时不自动提交。仅处理当前播放器弹题，其他可见题目只作上下文。提交前核对题面和全部选项，答案无效或题面变化时暂停。
- 过程题库和历史导出共用每题一行的 JSONL。区分候选答案、实际作答和平台公布的正确答案，无明确批阅反馈时省略正误标记。

## 验证

- 按[测试指南](tests/README.md)从项目根目录运行 `nu tests/run.nu`。核对签名、实际类型、字段和脱敏。列表覆盖零行、一行和多行。流另测 `describe --no-collect`、收集和提前停止，分页另测后续页错误。解析器用合成样本。
- `nu tests/player.nu` 仅用本地合成页面。真实播放和提交会改变学习记录，须另获明确授权。
- `nu tests/readonly.nu` 仅在必要且已授权时运行。按实际行为判断只读，允许无写入的 POST 查询，禁止提交、开始作答、发送已读回执或触发学习进度等写入。
- 线上只输出计数、布尔值和预定义错误类别。避免 `--debug`，禁止输出会话、Cookie、令牌、真实姓名、学校、标识、链接、源码、个人内容、原始异常或响应。

## 参考实现

课程和卡片参考 [FxxkStar](https://github.com/chettoy/FxxkStar) 和 [Chaoxing-PDF-Dumper](https://github.com/Fiatnorm/Chaoxing-PDF-Dumper)。资料目录参考 [chaoxing_mooc_downloader](https://github.com/Cfeat/chaoxing_mooc_downloader)、[chaoxing-downloader](https://github.com/Wxc-creator/chaoxing-downloader) 和 [ChaoXingDownloader](https://github.com/VirtualTowel/ChaoXingDownloader)。教务入口和资源整理参考 [chaoxing-course-helper](https://github.com/SamBUFF/chaoxing-course-helper) 与 [xuexitong-course-downloader](https://github.com/Trahex/xuexitong-course-downloader)。
